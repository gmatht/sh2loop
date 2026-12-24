#!/usr/bin/env bash
# setup_backends.sh — one git worktree per target backend, on branch
# backend/<lang>, all sharing the sh2perl submodule's core (ShIR + parser
# + node model). The lowering phase keeps the CORE single-owner; backend
# work (renderer, runtime, gate, metric) lives per-worktree.
#
#   setup_backends.sh [langs...]          create/verify worktrees (default:
#                                         perl js c python zig go rust sh java)
#   setup_backends.sh --sync [langs]      merge main into each worktree branch
#   setup_backends.sh --remove [langs]    remove the worktrees (keeps branches)
#   setup_backends.sh --frontends [langs] scaffold frontends/<lang>/ dirs
#                                         (workspace-side; no worktree — the
#                                         "scope" is the dir itself)
#   setup_backends.sh --build [scope]     build backends and/or frontends in
#                                         parallel; load-gated for heavy ops
#                                         (threshold = 1.5 × nproc, poll 60s)
#   setup_backends.sh --wait              wait for load to drop below threshold
#                                         (1.5×nproc), then exit 0. Workers
#                                         call this before each heavy op.
#   setup_backends.sh --start-workers     start one worker per backend worktree
#                                         and per frontend dir, each scoped to
#                                         its own part of the code; load-gated
#
# Merge discipline (see PLAN.md): workers commit on backend/<lang>, merge
# main in BEFORE each verification run, and push to main only when the
# commit does not touch the shared core (src/shir.rs, src/ir.rs,
# src/estree.rs, src/parser/). Core changes stay single-owner.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# pi quota gate (the 85%-in-30min burn): skip pi when the opencode-go quota is
# blocked — retry storms spend the rolling budget without landing fixes
[ -f "$ROOT/harness/quota-gate.sh" ] && . "$ROOT/harness/quota-gate.sh"
# Shared worker library (model, CLI, backoff, reporting). All env vars
# are overridable: WORKER_CLI=pi WORKER_MODEL=deepseek-v4-flash ...
[ -f "$ROOT/harness/worker_common.sh" ] && . "$ROOT/harness/worker_common.sh"
# Override defaults for setup_backends if not already set by worker_common.
# The WORKER_CLI/WORKER_MODEL/WORKER_EFFORT env vars from worker_common.sh
# are used by invoke_ai_with_backoff below.
SUB="$ROOT/sh2perl"
BT="$SUB/backends"   # worktrees live INSIDE the sh2perl submodule
# Install the shared pre-commit hook (blocks private copies of js-backends)
# into the submodule's common hooks dir so every backend worktree inherits it.
HOOKS_DIR="$SUB/.git/hooks"
[ -d "$HOOKS_DIR" ] || HOOKS_DIR="$(git -C "$SUB" rev-parse --git-common-dir)/hooks"
if [ -f "$ROOT/harness/js-backends-pre-commit.sh" ] && [ -d "$HOOKS_DIR" ]; then
  cp "$ROOT/harness/js-backends-pre-commit.sh" "$HOOKS_DIR/pre-commit"
  chmod +x "$HOOKS_DIR/pre-commit"
fi
                     # (they share the submodule's core); $ROOT/backends
                     # was a path inconsistency — the worktrees are here.
FT="$ROOT/frontends"
WORKSPACE="$ROOT"

DEFAULT_BACKEND_LANGS="perl js c python zig go rust sh java fish"
DEFAULT_FRONTEND_LANGS="py-sh-go go-sh posix-sh-go perl-sh-go fish-sh-go zsh-sh-go c-sh-go cpp-sh-go rust-frontend zig-sh-go powershell-sh-go"

# Active backends whose workers already run from the main checkout
# (main_loop_estree.pl only — the perl loop is retired); the per-worktree worker
# started by --start-workers is a *scoped complement* (it touches only
# its worktree's subdir + harness/*, not the shared core).
# [perl] retired 2026-09-29: main_loop_rust.pl is deleted (it measured the
# duplicate perl renderer, which is deleted too). An empty entry makes the
# scaffold print "not implemented yet" instead of exec'ing a missing file.
declare -A WORKER=( [perl]= [js]=main_loop_estree.pl )

# Load-gate: wait until the box is not busy, then proceed.
# Args: [threshold=1.5] [poll_secs=60] [max_wait_secs=1800]
#
# THE SIGNAL. This used to read /proc/loadavg field 2 — loadavg5 — against
# 1.5*nproc = 24, and it was wrong twice over, both in the same direction
# (throttle when the box is idle):
#
#   1. loadavg5 is a 5-MINUTE MOVING AVERAGE. When the box goes idle, load1
#      falls within seconds and load5 takes 5-15 minutes to cross back under
#      the threshold. The in-gate yield polls it every 5s for up to 120s, so
#      it re-reads the same stale number ~24 times and can only ever get the
#      same answer. Measured on this box: load1 7.15 while load5 9.34 — the
#      1-min field had already recovered and the 5-min had not.
#   2. loadavg counts runnable PLUS UNINTERRUPTIBLE (D-state) tasks. So the
#      IO wedge — 28-58 tasks in __lock_buffer, exactly the incident this
#      gate exists to damp — is what inflates it, while the actual CPU
#      saturation goes uncounted. That produced readings like `load5=33.65
#      > 24` recorded while the machine was 60.8% idle with ONE runnable
#      task and zero D-state.
#
# The signal is now the RUN QUEUE: how many threads are actually runnable
# right now. That is the literal definition of "busy", it responds within a
# sample, and it is what saturating work shows up as. Measured on this box:
# 3-5 runnable threads against 16 cores, versus load5's 9.34.
#
# D-state is still surfaced — it is the wedge signature — but as a SEPARATE,
# much tighter bound rather than being folded into one misleading average.
# WEDGE_DSTATE_MAX (default 8) trips only at the level the incident reached
# (28-58), not at the ordinary 0-2 of a healthy box, so it still damps a real
# wedge without firing on every blip.
#
# loadavg is retained as a FALLBACK for when /proc is unreadable or ps is
# unavailable, so the gate degrades to the old behaviour instead of to none.
#
# Env: LOAD_GATE_SIGNAL=queue|loadavg (default queue)
#      WEDGE_DSTATE_MAX=<int> (default 8)
#
# Count D-state (uninterruptible) threads in ONE process subtree only.
# Args: $1 = a pid that is an ancestor-or-self of the work we care about.
# Echoes the count; 0 if the subtree cannot be walked.
#
# WHY THIS EXISTS. The gate's load signal used to count D-state box-wide, so
# one operator's `qemu-system-i386` or an unrelated agent session could stall
# every backend gate (see wait_for_load's block comment for the measured
# 924-of-925 false positives). Scoping the count to the gate's own subtree
# keeps the wedge signature — the signal the yield exists for — while making
# it actionable: threads WE blocked are threads pausing us can drain.
#
# `-eLo` (threads) not `-e` (processes): one rustc is many runnable threads,
# and it is threads that block.
#
# Implementation: walk /proc, and for each thread read its PPID from
# /proc/<pid>/stat field 4. Recursing over a parent map is O(all pids) per
# level but the gate calls this at most 26 times per pass (once per
# GATE_YIELD_EVERY files), so the cost is irrelevant next to a corpus pass.
# `ps --ppid` would be one exec per level; the map is a single pass.
gate_subtree_tasks() {
  local root="$1"
  local -A kids=()
  local pid ppid
  while read -r pid ppid _; do
    [ -n "${ppid:-}" ] || continue
    kids[$ppid]="${kids[$ppid]:-} $pid"
  done < <(ps -eLo pid=,ppid=,stat= 2>/dev/null)
  local frontier="$root" next="" seen=" $root " p c
  local depth=0
  while [ -n "$frontier" ] && [ "$depth" -lt 64 ]; do
    next=""
    for p in $frontier; do
      for c in ${kids[$p]:-}; do
        case "$seen" in *" $c "*) continue ;; esac
        seen="$seen$c "
        next="$next $c"
      done
    done
    frontier="$next"
    depth=$((depth+1))
  done
  echo "${seen# }"
}

gate_own_dstate() {
  local root="$1"
  local p st n=0
  for p in $(gate_subtree_tasks "$root"); do
    st=$(awk '{print $3}' "/proc/$p/stat" 2>/dev/null) || continue
    case "$st" in D*) n=$((n+1)) ;; esac
  done
  echo "$n"
}

wait_for_load() {
  local threshold="${1:-1.5}"
  local poll_secs="${2:-60}"
  local max_wait="${3:-1800}"
  local nproc_val; nproc_val=$(nproc 2>/dev/null || echo 1)
  local max_load; max_load=$(awk -v n="$nproc_val" -v t="$threshold" 'BEGIN{printf "%d", n*t}')
  local wedge_max="${WEDGE_DSTATE_MAX:-8}"
  local signal="${LOAD_GATE_SIGNAL:-queue}"
  local waited=0
  while (( waited < max_wait )); do
    local busy=0 detail="" over=0
    if [ "$signal" = "loadavg" ] || ! [ -r /proc/loadavg ]; then
      # legacy path (and the fallback when /proc is unreadable)
      local load5; load5=$(awk '{print $2}' /proc/loadavg 2>/dev/null || echo 0)
      over=$(awk -v l="${load5:-0}" -v m="$max_load" 'BEGIN{print (l+0>m+0)?1:0}')
      detail="load5=${load5:-?}"
    else
      # run-queue depth: threads the scheduler could be running right now.
      # -L because loadavg counts THREADS on Linux; `ps -e` counts
      # processes and undercounts a box with busy rustc/qemu threads.
      #
      # D-STATE IS COUNTED OVER THIS GATE'S OWN SUBTREE, NOT BOX-WIDE.
      # It used to be `ps -eLo stat= | awk '$1 ~ /^D/'` — every
      # uninterruptible thread on the box, whoever owns it — and that made
      # the yield fire on other people's work. Measured 2026-10-01: of 925
      # yield pauses in one rust pass, `runq > 24` fired ONCE and
      # `dstate > WEDGE_DSTATE_MAX` fired 924 times, with observed D counts
      # of 12..131 against a threshold of 8. The tasks were qemu-system-i386,
      # rustc, python3 and unrelated `pir` sessions — a gate cannot throttle
      # those by pausing, and pausing did not help: the yield sits INSIDE the
      # `flock -o .gate.lock` region, so a gate waiting on a box-wide
      # condition held the one lock the other four workers need, and those
      # blocked workers could not drain the very D-state tasks the holder was
      # waiting for. That is the deadlock shape, and it is what produced the
      # 10-deep waiter queue.
      #
      # WHAT D-STATE IS FOR HERE. It is still the wedge signature the gate
      # exists to damp — but as a property of THIS gate's own work. If this
      # gate's compiles are the ones blocking on IO, pausing helps, because
      # they are the cause and will clear. If someone else's qemu is in
      # __lock_buffer, pausing this gate achieves nothing except stalling the
      # fleet.
      #
      # Env: GATE_DSTATE_SCOPE=self|box (default self). `box` restores the old
      # box-wide count for operators who want the blunt behaviour; it is kept
      # as an escape hatch because the wedge argument above is real, it is
      # just not this gate's to fix.
      local runq dstate
      runq=$(ps -eLo stat= 2>/dev/null | awk '$1 ~ /^R/{c++} END{print c+0}')
      if [ "${GATE_DSTATE_SCOPE:-self}" = "box" ]; then
        dstate=$(ps -eLo stat= 2>/dev/null | awk '$1 ~ /^D/{c++} END{print c+0}')
      else
        dstate=$(gate_own_dstate "$$")
      fi
      detail="runq=${runq:-?} dstate=${dstate:-?} scope=${GATE_DSTATE_SCOPE:-self}"
      # over = the run queue is deeper than the core count, OR the wedge
      # signature is present IN OUR OWN WORK. Either one means "not now".
      over=$(awk -v r="${runq:-0}" -v n="$nproc_val" -v d="${dstate:-0}" -v w="$wedge_max" \
             'BEGIN{print ((r+0>n+0)||(d+0>w+0))?1:0}')
    fi
    if (( over == 0 )); then return 0; fi
    echo "    ${detail} busy (>${max_load} runq or >${wedge_max} dstate of ${nproc_val} cores); waiting ${poll_secs}s (waited ${waited}s)..." >&2
    sleep "$poll_secs"
    waited=$((waited + poll_secs))
  done
  echo "    still busy after ${waited}s; proceeding" >&2
  return 1
}

# RAM gate: wait until MemAvailable (from /proc/meminfo) is above
# min_free (MB, default 2048). Swap is a SECONDARY signal, not an
# independent blocker: if MemAvailable is plentiful (>= min_free*2), high
# swap is ignored (swapped-out pages are stale; the system has room to
# pull them back). If MemAvailable is moderately low (min_free..min_free*2)
# AND swap is high (swap_frac > max_swap_frac, default 0.5), that is real
# pressure and we wait. Poll every poll_secs. Fail-open (return 1 on
# timeout) — same as wait_for_load.
# RAM is the binding constraint for the pi agents (xhigh thinking loads
# ~200-700MB each) and for cargo/go builds; the CPU gate alone does not
# protect against OOM.
wait_for_ram() {
  local min_free="${1:-2048}"
  local max_swap_frac="${2:-0.5}"
  local poll_secs="${3:-30}"
  local max_wait="${4:-1800}"
  local waited=0
  while (( waited < max_wait )); do
    local avail_kb swap_tot_kb swap_used_kb
    avail_kb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)
    swap_tot_kb=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo)
    swap_used_kb=$(awk -v t="$swap_tot_kb" -v f="$(awk '/^SwapFree:/{print $2}' /proc/meminfo)" 'BEGIN{print t-f}')
    local avail_mb=$(( avail_kb / 1024 ))
    local tight=0
    if (( avail_mb < min_free )); then
      tight=1  # low RAM = OOM risk, regardless of swap
    elif (( avail_mb < min_free * 2 )); then
      # moderate RAM: high swap is the secondary pressure signal
      if (( swap_tot_kb > 0 )); then
        if awk -v u="$swap_used_kb" -v t="$swap_tot_kb" -v m="$max_swap_frac" 'BEGIN{exit !(u/t > m)}'; then tight=1; fi
      fi
      # else (plenty of RAM) high swap is ignored
    fi
    if (( tight == 0 )); then return 0; fi
    echo "    memAvail=${avail_mb}MB < ${min_free}MB (or moderate + swap ${swap_used_kb}/${swap_tot_kb} > ${max_swap_frac}); waiting ${poll_secs}s (waited ${waited}s)..." >&2
    sleep "$poll_secs"
    waited=$((waited + poll_secs))
  done
  echo "    RAM still tight after ${waited}s; proceeding (fail-open)" >&2
  return 1
}

# Run a command under the load gate. If --light, skip the gate.
# Returns the command's exit status.
gated() {
  local light=0
  [[ "${1:-}" == "--light" ]] && { light=1; shift; }
  if (( light )); then
    "$@"
  else
    if wait_for_load; then echo "    ok (load ok)"; else echo "    ok (load warn)"; fi
    "$@"
  fi
}

# Invoke the configured AI CLI for a scoped fix (with exponential backoff).
# Uses WORKER_CLI (default cmd) + WORKER_MODEL (default Laguna) from
# harness/worker_common.sh. Args: $1=log_file, $2=scope_label,
# $3=scope_dir, $4=prompt_body.
pi_fix() {
  local log="$1" scope_label="$2" scope_dir="$3" body="$4"
  local prompt_file; prompt_file=$(mktemp --suffix=.pi-prompt)
  {
    printf '%s\n' "$body"
    printf '\n--- SCOPE ---\n'
    printf 'Work only inside: %s\n' "$scope_dir"
    printf 'Also allowed (shared test infra): %s/harness/\n' "$WORKSPACE"
    printf 'NEVER touch: %s/sh2perl/src/shir.rs, %s/sh2perl/src/ir.rs, %s/sh2perl/src/estree.rs, %s/sh2perl/src/parser/ (single-owner core)\n' \
      "$WORKSPACE" "$WORKSPACE" "$WORKSPACE" "$WORKSPACE"
  } > "$prompt_file"
  if ! quota_ok "$scope_label"; then
    echo "    [$scope_label] QUOTA-BLOCKED — skipping AI (rolling budget preserved)" >> "$log"
    rm -f "$prompt_file"
    return 0
  fi
  echo "    [$scope_label] invoking $WORKER_CLI ($WORKER_MODEL)..." >> "$log"
  # RAM gate (fail-open, up to 10 min): don't start while RAM is tight
  wait_for_ram 2048 0.5 30 600 || true
  if invoke_ai_with_backoff "$prompt_file" "$log"; then
    echo "    [$scope_label] AI fix complete" >> "$log"
  else
    echo "    [$scope_label] AI fix FAILED" >> "$log"
    mark_pi_outcome 1 "$scope_label" "$log"
  fi
  rm -f "$prompt_file"
}

# Per-language build command. Returns the command (echo) — call gated()
# to run it. light=1 for syntax/parse checks; 0 for full build + corpus.
build_cmd() {
  local kind="$1" lang="$2"
  case "$kind:$lang" in
    backend:perl|backend:js)         echo "cargo build --manifest-path $SUB/Cargo.toml" ;;
    backend:c|backend:python|backend:rust|backend:zig|backend:sh|backend:java|backend:fish)
                                echo "cargo build --manifest-path $SUB/Cargo.toml" ;;
    backend:go)                     echo "true" ;;  # no Go renderer yet; build = noop
    frontend:py-sh)                 echo "python3 -c 'import ast; ast.parse(open(\"$FT/py-sh/pysh.py\").read())'" ;;
    frontend:go-sh)                 echo "go build -o /tmp/go-sh-build $FT/go-sh/" ;;
    frontend:cpp-sh-go)             echo "make -C $FT/cpp-sh-go build" ;;
    frontend:zig-sh-go)             echo "make -C $FT/zig-sh-go build" ;;
    frontend:powershell-sh-go)      echo "make -C $FT/powershell-sh-go build" ;;
    *) echo "echo 'no build for $kind:$lang' && true" ;;
  esac
}

ensure_worktree () {
  local lang="$1"
  local dir="$BT/$lang" branch="backend/$lang"
  mkdir -p "$BT"
  if git -C "$SUB" worktree list --porcelain | command grep -q "^worktree $dir$"; then
    echo "  [$lang] worktree exists: $dir ($(git -C "$dir" rev-parse --abbrev-ref HEAD))"
  else
    if git -C "$SUB" show-ref --verify --quiet "refs/heads/$branch"; then
      git -C "$SUB" worktree add "$dir" "$branch" >/dev/null
    elif git -C "$SUB" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
      git -C "$SUB" worktree add -b "$branch" "$dir" "origin/$branch" >/dev/null
    else
      git -C "$SUB" worktree add -b "$branch" "$dir" >/dev/null
    fi
    echo "  [$lang] created worktree $dir on $branch"
  fi
}

# ensure_js_backends_symlink <lang>: make sure backends/<lang>/js-backends is
# a symlink to ../../js-backends (the shared source), so a backend never
# keeps a private copy. Backends that legitimately keep a real copy (go, the
# template) are skipped. A real directory is never deleted silently; the
# operator must remove it first (the drift guard reports it).
ensure_js_backends_symlink () {
  local lang="$1"
  local dir="$BT/$lang" link="$BT/$lang/js-backends"
  [ "$lang" = "go" ] && return 0   # go keeps a real copy (template)
  [ -d "$dir" ] || return 0
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    echo "  [$lang] js-backends is a real dir, not a symlink — leave it or remove it" >&2
    return 0
  fi
  [ -L "$link" ] && [ "$(readlink "$link")" = "../../js-backends" ] && return 0
  rm -f "$link"
  ln -s ../../js-backends "$link"
  echo "  [$lang] js-backends -> ../../js-backends"
}

sync_worktree () {
  local lang="$1"
  local dir="$BT/$lang" branch="backend/$lang"
  [ -e "$dir/.git" ] || { echo "  [$lang] no worktree — run setup first"; return; }
  echo "  [$lang] merging main into $branch"
  # fetch first (either from the worktree's remote or the submodule's), then
  # actually run the merge. NOTE: the merge must be a SEPARATE statement from
  # the fetch — chaining them with ||/&& makes the merge conditional on the
  # fetch's exit code (the old one-liner short-circuited the merge whenever
  # the fetch succeeded, so --sync never merged anything).
  git -C "$dir" fetch origin main 2>/dev/null || git -C "$SUB" fetch origin main 2>/dev/null || true
  if git -C "$dir" merge main -m "merge main into $branch" --no-edit >/dev/null 2>&1; then
    echo "  [$lang] merged cleanly"
  else
    echo "  [$lang] MERGE CONFLICT — resolve in $dir by hand, then re-run"
  fi
}

remove_worktree () {
  local lang="$1"
  local dir="$BT/$lang"
  git -C "$SUB" worktree remove --force "$dir" 2>/dev/null \
    && echo "  [$lang] removed worktree" || echo "  [$lang] no worktree"
}

scaffold () {
  local lang="$1"
  local dir="$BT/$lang" worker="${WORKER[$lang]:-}"
  # per-worktree worker entry
  cat > "$dir/run_worker.sh" <<EOF
#!/usr/bin/env bash
# Run the $lang backend worker from THIS worktree.
cd "\$(dirname "\$0")"
EOF
  if [ -n "$worker" ]; then
    cat >> "$dir/run_worker.sh" <<EOF
nohup perl "$ROOT/$worker" >> "$ROOT/loop-$lang.log" 2>&1 &
echo "$lang worker started (PID \$!) — log: $ROOT/loop-$lang.log"
EOF
  else
    cat >> "$dir/run_worker.sh" <<EOF
echo "[$lang] backend not implemented yet — scaffold: renderer + runtime + gate + metric in this worktree"
EOF
  fi
  chmod +x "$dir/run_worker.sh"
  # per-worktree contract
  cat > "$dir/BACKEND.md" <<EOF
# $lang backend (worktree: $dir, branch: backend/$lang)

Shared core (do NOT fork): src/shir.rs (ShIR + lowering), src/ir.rs,
src/estree.rs (node model), src/parser/. Consume the ShIR; render it in
your language's idioms.

Yours (in THIS worktree): the renderer, the runtime namespace, the corpus
gate, and the sh2.*-usage metric for $lang.

Merge discipline:
- commit on backend/$lang; merge main BEFORE each verification run
- push to main only when the commit does NOT touch the shared core
- core changes are single-owner (the estree worker during the lowering
  phase) — queue, don't fork

Verify: the corpus gate must stay 100% and the metric must only go down.

Policy (2026-08-25, AGENTS.md §Backend worktree discipline — binding):
merge main before every verification run; translate constructs into
NATIVE backend idioms (fork/exec is a last-resort fallback, catalogued
in docs/backend-<lang>-limitations.md); share reusable lowerings as
drop-in shIR->shIR transforms under src/transforms/ linked via
build.rs codegen — never fork shared dispatch code.
EOF
}

# Frontend scaffold: analogous to scaffold() but for frontends/<lang>/.
# Frontends are workspace-side dirs (no worktree — the "scope" is the
# dir itself). The run_frontend_worker.sh loops: build (gated) → if a
# gate script exists in the dir, run it (gated) → commit within scope
# → sleep. The fix-scope = frontends/<lang>/ + harness/* (shared test
# infra); does NOT touch the core.
scaffold_frontend () {
  local lang="$1"
  local dir="$FT/$lang"
  mkdir -p "$dir"
  cat > "$dir/run_frontend_worker.sh" <<EOF
#!/usr/bin/env bash
# $lang frontend worker — runs in THIS dir, scope = frontends/$lang/ +
# harness/* (shared test infra). Does NOT touch the core
# (src/shir.rs, src/ir.rs, src/estree.rs, src/parser/) — those are
# single-owner (the estree worker during the lowering phase).
set -euo pipefail
cd "\$(dirname "\$0")"
WORKSPACE="$WORKSPACE"
LOG="$WORKSPACE/loop-frontend-$lang.log"
# Worker cgroup enrollment (harness/WorkerPool.pm): this frontend worker
# runs inside sh2workers; best-effort (unprivileged WSL → cooperative).
perl "\$WORKSPACE/harness/WorkerPool.pm" --enter-worker \$\$ >> "\$LOG" 2>&1 || true
echo "[\$(date +%FT%T)] frontend $lang worker started (pid=\$\$, scope=$dir)" >> "\$LOG"
while true; do
  # light ops (no load gate): git status, scope check
  # WORK-STEALING: a leased slot is run by a desktop — yield until released
  if [ -f "$WORKSPACE/.leases/$lang" ]; then
    echo "[\$(date +%FT%T)] frontend $lang: leased to \$(cut -d' ' -f1 "\$WORKSPACE/.leases/$lang") — yielding" >> "\$LOG"
    sleep 300; continue
  fi
  changes=\$(git -C "\$WORKSPACE" status --porcelain 2>/dev/null \
            | awk '/^.. /{print \$2}' \
            | awk -v d="${dir#$WORKSPACE/}" '\$0 ~ "^"d"/" || \$0 ~ /^harness\//' \
            || true)
  if [ -n "\$changes" ]; then
    # heavy: wait for low load, then build (the --noop-gated prints
    # the build cmd for this scope; we then run it gated).
    bash "\$WORKSPACE/setup_backends.sh" --wait 2>>"\$LOG" || true
    bash "\$WORKSPACE/setup_backends.sh" --noop-gated frontend $lang 2>>"\$LOG" >/dev/null \
      && eval "\$(bash "\$WORKSPACE/setup_backends.sh" --noop-gated frontend $lang)" 2>>"\$LOG"
    git -C "\$WORKSPACE" add \$changes 2>>"\$LOG" || true
    git -C "\$WORKSPACE" commit -m "frontend $lang: build/fix" 2>>"\$LOG" || true
  fi
  sleep 300
done
EOF
  chmod +x "$dir/run_frontend_worker.sh"
  cat > "$dir/FRONTEND.md" <<EOF
# $lang frontend (dir: $dir)

Workspace-side dir; no git worktree. The "scope" is this dir +
harness/* (shared test infra).

Yours (in THIS dir): the lexer, parser, emitter, and any tests
specific to this frontend.

Shared (do NOT fork): frontends/shir-contract/, frontends/check_contract.py,
frontends/equiv.py, frontends/test_pipe.py, frontends/plan.md,
frontends/cxx-rust-adequacy.md — these are cross-frontend contracts
and tests, maintained centrally. Also: the core
(src/shir.rs, src/ir.rs, src/estree.rs, src/parser/) is single-owner
(the estree worker during the lowering phase).

Worker: $dir/run_frontend_worker.sh
EOF
}

# --build: parallel build of backends and/or frontends. Heavy ops are
# load-gated (wait_for_load). Scope = "backends" | "frontends" | "all".
do_build () {
  local scope="${1:-all}"
  # Load-gate the whole batch: wait for load < 1.5×nproc before
  # starting any builds. (Per-build gating would defeat parallelism.)
  wait_for_load || true
  local -a langs=()
  case "$scope" in
    backends)  langs=(perl js c python zig go rust sh java fish) ;;
    frontends) langs=(py-sh-go go-sh c-sh-go cpp-sh-go) ;;
    all|*)     langs=(perl js c python zig go rust sh java fish py-sh go-sh c-sh-go cpp-sh-go) ;;
  esac
  echo "=== build: scope=$scope langs=${langs[*]} ==="
  # parallel: run each build in background, wait for all. Bound the
  # parallelism at nproc (each cargo/go build is CPU-heavy).
  local -a pids=()
  local par; par=$(nproc 2>/dev/null || echo 2)
  for lang in "${langs[@]}"; do
    # decide kind
    local kind="backend"
    case "$lang" in py-sh|go-sh|posix-sh|busybox-ash|fish|zsh|perl-sh|cpp-sh|rust-sh|c-sh-go|cpp-sh-go|rust-frontend) kind="frontend" ;; esac
    local cmd; cmd=$(build_cmd "$kind" "$lang")
    echo "  [$kind:$lang] build: $cmd"
    (
      out=$("$cmd" 2>&1) && echo "  [$kind:$lang] build OK" \
        || echo "  [$kind:$lang] build FAIL: $out"
    ) &
    pids+=($!)
    # bound parallelism
    if (( ${#pids[@]} >= par )); then
      wait "${pids[@]}" 2>/dev/null || true
      pids=()
    fi
  done
  wait "${pids[@]}" 2>/dev/null || true
}

# --start-workers: launch one scoped worker per backend worktree and
# per frontend dir. Each worker: build (gated) → optional gate (gated)
# → commit within scope → sleep. The fix-scope per worker is the
# worktree's language dir + harness/* (backends) or frontends/<lang>/
# + harness/* (frontends). Does NOT touch the shared core.
do_start_workers () {
  echo "=== start-workers (load-gated; threshold=1.5×nproc) ==="
  for lang in $DEFAULT_BACKEND_LANGS; do
    local dir="$BT/$lang"
    [ -d "$dir" ] || { echo "  [$lang] no worktree — skip (run setup first)"; continue; }
    if [ -f "$dir/loop-backend-$lang.pid" ] && kill -0 "$(cat "$dir/loop-backend-$lang.pid")" 2>/dev/null; then
      echo "  [$lang] worker already running (pid $(cat "$dir/loop-backend-$lang.pid"))"
      continue
    fi
    # fleet niceness: heavy (19) — the estree worker (nice 5) owns the
    # shared CPU; the backend/frontend workers yield to it
    nice -n 19 nohup bash -c "
      set -euo pipefail
      # supervisor: restart the worker up to 5 times when it dies
      attempts=0
      while [ \$attempts -lt 5 ]; do
        attempts=\$((attempts+1))
        echo \"[\$(date +%FT%T)] $lang: worker attempt \$attempts\" >> '$WORKSPACE/loop-backend-$lang.log'
        bash '$WORKSPACE/setup_backends.sh' --run-backend-worker '$lang'
        echo \"[\$(date +%FT%T)] $lang: worker exited (attempt \$attempts) — restarting in 5s\" >> '$WORKSPACE/loop-backend-$lang.log'
        sleep 5
      done
      echo \"[\$(date +%FT%T)] $lang: gave up after 5 attempts — re-run --start-workers\" >> '$WORKSPACE/loop-backend-$lang.log'
    

    " >/dev/null 2>&1 &
    echo $! > "$dir/loop-backend-$lang.pid"
    echo "  [$lang] worker started (pid $(cat "$dir/loop-backend-$lang.pid")) — log: $WORKSPACE/loop-backend-$lang.log"
  done
  do_start_frontend_workers
}

do_start_frontend_workers () {
  echo "=== start-frontend-workers ==="
  for lang in $DEFAULT_FRONTEND_LANGS; do
    local dir="$FT/$lang"
    [ -d "$dir" ] || { echo "  [$lang] no frontend dir — skip (run --frontends first)"; continue; }
    [ -f "$dir/run_frontend_worker.sh" ] || { echo "  [$lang] no run_frontend_worker.sh — skip (run --frontends first)"; continue; }
    if [ -f "$WORKSPACE/loop-frontend-$lang.pid" ] && kill -0 "$(cat "$WORKSPACE/loop-frontend-$lang.pid")" 2>/dev/null; then
      echo "  [$lang] worker already running (pid $(cat "$WORKSPACE/loop-frontend-$lang.pid"))"
      continue
    fi
    # startup is a fork — no load gate needed. The per-iteration --wait
    # inside the worker handles the real heavy ops (build/test).
    : # no-op
    nice -n 19 nohup bash -c "
      # frontend supervisor: restart the worker up to 5 times when it dies
      attempts=0
      while [ \$attempts -lt 5 ]; do
        attempts=\$((attempts+1))
        echo \"[\$(date +%FT%T)] frontend $lang: worker attempt \$attempts\" >> '$WORKSPACE/loop-frontend-$lang.log'
        bash '$dir/run_frontend_worker.sh'
        echo \"[\$(date +%FT%T)] frontend $lang: worker exited (attempt \$attempts) — restarting in 5s\" >> '$WORKSPACE/loop-frontend-$lang.log'
        sleep 5
      done
      echo \"[\$(date +%FT%T)] frontend $lang: gave up after 5 attempts\" >> '$WORKSPACE/loop-frontend-$lang.log'
    " >/dev/null 2>&1 &
    echo $! > "$WORKSPACE/loop-frontend-$lang.pid"
    echo "  [$lang] worker started (pid $(cat "$WORKSPACE/loop-frontend-$lang.pid")) — log: $WORKSPACE/loop-frontend-$lang.log"
  done
}

MODE=setup
SCOPE=all
case "${1:-}" in
  --sync)         MODE=sync; shift ;;
  --check)        MODE=check; shift ;;
  --remove)       MODE=remove; shift ;;
  --frontends)    MODE=frontends; shift ;;
  --build)        MODE=build; shift; SCOPE="${1:-all}"; shift || true ;;
  --start-workers) MODE=start-workers; shift ;;
  --start-frontend-workers) MODE=start-frontend-workers; shift ;;
  --start-backend-worker) # start ONE backend worker supervisor (like
                  # --start-workers, but a single lang — on-demand).
                  # Usage: setup_backends.sh --start-backend-worker <lang>
                  shift; bw_lang="$1"; bw_dir="$BT/$bw_lang"
                  [ -d "$bw_dir" ] || { echo "no worktree: $bw_lang" >&2; exit 2; }
                  if [ -f "$bw_dir/loop-backend-$bw_lang.pid" ] && kill -0 "$(cat "$bw_dir/loop-backend-$bw_lang.pid")" 2>/dev/null; then
                    echo "[$bw_lang] worker already running (pid $(cat "$bw_dir/loop-backend-$bw_lang.pid"))"
                    exit 0
                  fi
                  nice -n 19 nohup bash -c "
                    set -euo pipefail
                    attempts=0
                    while [ \$attempts -lt 5 ]; do
                      attempts=\$((attempts+1))
                      echo \"[\$(date +%FT%T)] $bw_lang: worker attempt \$attempts\" >> '$WORKSPACE/loop-backend-$bw_lang.log'
                      bash '$WORKSPACE/setup_backends.sh' --run-backend-worker '$bw_lang'
                      echo \"[\$(date +%FT%T)] $bw_lang: worker exited (attempt \$attempts) — restarting in 5s\" >> '$WORKSPACE/loop-backend-$bw_lang.log'
                      sleep 5
                    done
                  " >/dev/null 2>&1 &
                  echo $! > "$bw_dir/loop-backend-$bw_lang.pid"
                  echo "[$bw_lang] backend worker started (pid $(cat "$bw_dir/loop-backend-$bw_lang.pid")) — log: $WORKSPACE/loop-backend-$bw_lang.log"
                  exit 0 ;;
  --start-janitor-worker) # the BACKLOG JANITOR: classifies the OLD core requests
                  # (open + stalled) with reasons, converts the good ones to NEW-spec
                  # marketplace bundles (transform.rs + register + manifest + OFFERED-TO)
                  # in core-requests/transforms/, records verdicts in
                  # core-requests/janitor-verdicts.tsv. The AUTHOR side (LLM); the core
                  # worker gates what it submits. Scope: core-requests/ only.
                  nohup nice -n 15 bash "$ROOT/run_janitor_worker.sh" \
                    >> "$WORKSPACE/loop-janitor-worker.log" 2>&1 &
                  echo "janitor worker started (pid $!) — log: $WORKSPACE/loop-janitor-worker.log"
                  exit 0 ;;
  --start-core-worker) # the CORE/CONTRACT worker (TRANSLATE_ONE_APPLICATION fleet
                  # role #1): single owner of the shared IR + the A1 contract + the
                  # transforms + the core-requests queue + the A1-native check
                  # (check_qx_shir.py). Highest priority — every backend/frontend
                  # queues to it. Scope: sh2perl/src/ + core-requests/ + harness A1
                  # checks; the estree worker defers requests (CORE_WORKER_ACTIVE=1).
                  #
                  # SUPERVISED (the backend workers' pattern): run_core_worker.sh
                  # was launched bare, so ANY exit (its own build-lock preemption
                  # during another worker's long cargo hold, the shared-target
                  # build, an OOM kill) left the fleet with NO core gate until a
                  # human noticed. It is now wrapped in a restart loop with a
                  # pidfile, so a crash self-heals.
                  #
                  # The cap was 5 attempts, which BURNT OUT: run_core_worker.sh
                  # exits rc=0 after every single iteration (normal for a
                  # one-shot gate pass — a supervisor restart IS the loop), so
                  # five attempts are consumed in ~12 minutes and the fleet is
                  # left coreless again. Distinguish the two cases:
                  #   rc=0  -> a completed iteration, not a crash: restart
                  #            immediately and do NOT count it against a cap
                  #   rc!=0 -> a genuine crash: count it; after MAX crashes in
                  #            a row, keep going but log loudly, and never give
                  #            up permanently — the core gate is fleet-critical
                  #            and a missing core is worse than a noisy one.
                  if [ -f "$WORKSPACE/loop-core-worker.pid" ] && \
                     kill -0 "$(cat "$WORKSPACE/loop-core-worker.pid")" 2>/dev/null; then
                    echo "core worker already running (pid $(cat "$WORKSPACE/loop-core-worker.pid"))"
                    exit 0
                  fi
                  nice -n 5 nohup bash -c "
                    set -uo pipefail
                    crashes=0
                    while true; do
                      echo \"[\$(date +%FT%T)] core: worker iteration start (crashes=\$crashes)\" >> '$WORKSPACE/loop-core-worker.log'
                      rc=0
                      bash '$WORKSPACE/run_core_worker.sh' || rc=\$?
                      if [ \$rc -eq 0 ]; then
                        # completed iteration — a normal one-shot pass, not a crash
                        sleep 2
                      else
                        crashes=\$((crashes+1))
                        echo \"[\$(date +%FT%T)] core: worker EXITED rc=\$rc after its iteration (consecutive crashes=\$crashes) — restarting in 5s\" >> '$WORKSPACE/loop-core-worker.log'
                        if [ \$crashes -ge 5 ]; then
                          echo \"[\$(date +%FT%T)] core: WARNING — \$crashes consecutive non-zero exits; the supervisor NEVER gives up (a missing core gate is worse than a noisy one), but this needs a human look\" >> '$WORKSPACE/loop-core-worker.log'
                        fi
                        sleep 5
                      fi
                    done
                  " >> "$WORKSPACE/loop-core-worker.log" 2>&1 &
                  echo $! > "$WORKSPACE/loop-core-worker.pid"
                  echo "core worker started (pid $(cat "$WORKSPACE/loop-core-worker.pid")) — log: $WORKSPACE/loop-core-worker.log"
                  exit 0 ;;
  --start-go-idiom-worker) # the Go idiom-triage worker (TRANSLATE_ONE_APPLICATION
                  # mining loop): on demand, mines NEW Go idioms from our own
                  # Go frontends and grows templates/go/ (probes + classification
                  # via pi; frontend gaps fixed in-scope, boundaries escalated to
                  # core-requests). Trigger: touch .go-idiom-trigger. Scope:
                  # frontends/go-sh/ + harness/ + fail-go — never the core.
                  nohup nice -n 19 bash "$ROOT/run_go_idiom_worker.sh" \
                    >> "$WORKSPACE/loop-go-idiom-worker.log" 2>&1 &
                  echo "go idiom-triage worker started (pid $!) — log: $WORKSPACE/loop-go-idiom-worker.log"
                  exit 0 ;;
  --start-triage-worker) # the cross-product triage worker (frontend corpus ×
                  # backend). Rotates frontends, sweeps each through ALL
                  # backends, escalates NEW failures by class (frontend →
                  # --pi-fix-frontend; backend → a core-request), and
                  # regenerates triage/report.json for external consumers.
                  # Verdicts: triage/verdicts.tsv (see harness/triage.sh).
                  nohup nice -n 19 bash "$ROOT/run_triage_worker.sh" \
                    >> "$WORKSPACE/loop-triage-worker.log" 2>&1 &
                  echo "triage worker started (pid $!) — log: $WORKSPACE/loop-triage-worker.log"
                  exit 0 ;;
  --run-backend-worker) # internal: run ONE backend worker loop until it
                  # dies (the start-workers supervisor relaunches it up to
                  # 5 times). Usage: setup_backends.sh --run-backend-worker <lang>
                  shift; rw_lang="$1"; rw_dir="$BT/$rw_lang"
                  export WORKSPACE LOG
                  LOG="$WORKSPACE/loop-backend-$rw_lang.log"
                  # Model rotation: the two sh2-native backends (rust, c) are
                  # group A of the four-hour rotation. Setting the key routes
                  # every AI fix through harness/ai_invoke.py, which selects the
                  # phase's model, applies the Laguna daily-quota fallback, and
                  # records exact token usage. Other backends keep the direct
                  # WORKER_CLI path, so their behavior is unchanged.
                  #
                  # Rotation bypass (operator, 2026-10-10): WORKER_ROTATE_OFF=1
                  # drops this worker to the direct WORKER_CLI path.
                  # harness/ai_invoke.py invokes cmd only, so a rotated worker
                  # cannot run any other CLI; the bypass (honored here, in the
                  # fix entry points, and in start-worker.sh) keeps every AI
                  # fix on the operator-selected CLI + model.
                  if [ -z "${WORKER_ROTATE_OFF:-}" ]; then
                    case "$rw_lang" in
                      rust|c|fish|zsh) export WORKER_ROTATE_WORKER="$rw_lang" ;;
                    esac
                  else
                    export WORKER_ROTATE_WORKER=""
                  fi
                  # Worker cgroup enrollment (harness/WorkerPool.pm): this
                  # backend worker's whole tree (builds, gates) runs inside
                  # sh2workers. Best-effort: unprivileged WSL → cooperative.
                  perl "$WORKSPACE/harness/WorkerPool.pm" --enter-worker $$ >> "$LOG" 2>&1 || true
                  cd "$rw_dir" || exit 1
                  fail_count=0
                  # How long to wait after a gate red whose AI calls were all
                  # blocked by provider quota. Default matches
                  # harness/quota-gate.sh's COOLDOWN_S (1800) so the two agree
                  # on what "the quota wall lasts" means; override for a
                  # test.
                  rw_quota_cooldown_s="${WORKER_QUOTA_COOLDOWN_S:-1800}"
                  # How long to wait for a core that is both CLEAN and
                  # BUILDING after a core-build break. This was 3600, and
                  # 3600 was not a backstop — it was the normal outcome: on
                  # 2026-09-30 the three live workers hit "core still dirty
                  # after 1h" 28 times against 7 times reaching a clean tree
                  # (perl 9/1, c 9/3, rust 10/3), because a dirty EPISODE
                  # spans the core owner's whole WIP window (median gap
                  # between src/ commits ~20 min), not the gap between
                  # commits. Each episode then cost a further 2h in
                  # --worker-trapped, for a core the gate would have built
                  # fine. 900 is above the observed WIP window and below the
                  # episode; the buildability probe inside the loop usually
                  # ends the wait on its first iteration anyway.
                  CORE_DIRTY_WAIT_S="${CORE_DIRTY_WAIT_S:-900}"
                  # ── runtime-delegation budget (2026-10-09) ────────────────
                  # When a worker's gate is GREEN but its runtime-helper call
                  # count exceeds this, the loop invokes the AI to lower the
                  # constructs NATIVELY instead of idling. 0 disables (old
                  # behaviour: "green means done").
                  #
                  # WHY A DEFAULT AND NOT A PER-LANG ONE. The counts are NOT
                  # comparable across backends — each has its own runtime API
                  # size (the metric's own caveat) — so a single threshold is
                  # deliberately crude. It is a FLOOR on "worth an AI call",
                  # not a ranking: 2000 is far below every measured backend's
                  # current count (c 30392, rust ~3.5k, perl 3608, fish/zsh
                  # similar) so it does not single anyone out, and far above
                  # noise. Tighten per-backend once a first reduction is
                  # observed and the real slope is known.
                  #
                  # The cooldown is what keeps this from becoming a churn
                  # loop: a backend that cannot move its number waits, it
                  # does not spin.
                  rw_rt_budget="${SH2_RT_BUDGET:-2000}"
                  rw_rt_cooldown_s="${SH2_RT_REDUCE_COOLDOWN_S:-900}"
                  # GENERATION MARKER (operator, 2026-10-10): verdict reads
                  # below must only see THIS run's lines. The log is
                  # append-only across supervisor restarts, so a bare
                  # `tail -50` on a quiet log reads the PREVIOUS generation's
                  # verdicts: a restarted worker saw a stale "core build
                  # FAILED" and trapped without ever gating (measured on the
                  # remote box, whose sparse log kept 8h-old failures in the
                  # window). On huge local logs the window covers seconds and
                  # the bug hides — same defect, masked by volume.
                  rw_log_mark=$(wc -l < "$LOG" 2>/dev/null || echo 0)
                  while true; do
                    # WORK-STEALING: a leased slot is run by a desktop.
                    # HEARTBEAT + RECLAIM: a stale lease (the desktop
                    # vanished — no heartbeat for 10 min) is reaped; and
                    # when the SERVER has spare compute (load < 0.6*nproc)
                    # the work comes back even from a live desktop.
                    load1=$(awk '{print $1}' /proc/loadavg)
                    nproc=$(nproc)
                    if [ -f "$WORKSPACE/.leases/$rw_lang" ]; then
                      lts=$(cut -d' ' -f2 "$WORKSPACE/.leases/$rw_lang")
                      lage=$(( $(date +%s) - lts ))
                      if [ "$lage" -gt 600 ]; then
                        rm -f "$WORKSPACE/.leases/$rw_lang"
                        echo "[$(date +%FT%T)] $rw_lang: reaped stale lease (${lage}s old) — resuming" >> "$LOG"
                      elif awk -v l="$load1" -v n="$nproc" 'BEGIN { exit !(l < 0.6 * n) }'; then
                        rm -f "$WORKSPACE/.leases/$rw_lang"
                        echo "[$(date +%FT%T)] $rw_lang: server has spare compute (load $load1) — reclaimed" >> "$LOG"
                      else
                        echo "[$(date +%FT%T)] $rw_lang: leased to $(cut -d' ' -f1 "$WORKSPACE/.leases/$rw_lang") — yielding" >> "$LOG"
                        sleep 300; continue
                      fi
                    fi
                    # CPU+RAM gate before the heavy phase (parity with the
                    # frontend workers' per-iteration --wait): load <=
                    # 1.5×nproc AND >= 2048MB RAM free before building. A
                    # cold start still races (all workers pass an idle gate)
                    # but the steady-state iterations serialize on load.
                    bash "$WORKSPACE/setup_backends.sh" --wait >> "$LOG" 2>&1 || true
                    # HARD-SERIALIZE the build+test phase across ALL backend
                    # workers: one cargo build at a time (a cold start races
                    # the --wait gate — every worker passes an idle load —
                    # and N concurrent builds thrash a small box; the flock
                    # makes the heavy phase one-at-a-time regardless).
                    # NOTE: the gate is an `if` CONDITION, not `cmd; rc=$?`
                    # — under set -e the failing subshell would kill the
                    # worker before the core-build-break branch can run.
                    # `flock -o` (not `flock 9` + a redirect): -o closes the
                    # lock fd in the GATE, so every example the gate runs
                    # cannot inherit the lock. Without it an example that
                    # spawns a background producer (the corpus's `mkfifo` +
                    # `while true; do echo .; sleep 1; done` shape) keeps the
                    # fd in a reparented process that outlives the gate, and
                    # the flock is never released: the next worker blocks in
                    # its gate call forever, its `--backend-gate` never
                    # starts, and the worker log goes silent with no error
                    # anywhere. Observed 2026-09-28 — rust wedged 6.1h behind
                    # a leaked holder, c queued behind it. The session sweep
                    # (harness/kill-session.sh) cannot help here: the orphan
                    # is reparented to init, so it is in no session of ours
                    # to match. -o is only valid in flock's FILE form
                    # (`flock -o FILE cmd`); with a bare fd the option is
                    # parsed as the command and fails "Permission denied".
                    if flock -o "$WORKSPACE/.gate.lock" \
                         bash "$WORKSPACE/setup_backends.sh" --backend-gate "$rw_lang" >> "$LOG" 2>&1; then
                      gate_rc=0
                    else
                      gate_rc=$?
                    fi
                    if [ $gate_rc -eq 0 ]; then
                      fail_count=0
                      changes=$(git -C "$WORKSPACE" status --porcelain 2>/dev/null \
                                | awk '/^.. /{print $2}' \
                                | awk -v d="${rw_dir#$WORKSPACE/}" '$0 ~ "^"d"/" || $0 ~ /^harness\//' || true)
                      if [ -n "$changes" ]; then
                        if grep -lE '^(<<<<<<<|=======|>>>>>>>)' $changes 2>/dev/null | command grep -q .; then
                          echo "[$(date +%FT%T)] $rw_lang: conflict markers in staged files — NOT committing" >> "$LOG"
                        elif echo "$changes" | command grep -q '^harness/'; then
                          if (cd "$WORKSPACE" && perl fail-estree --gate >/dev/null 2>&1); then
                            git -C "$WORKSPACE" add $changes 2>/dev/null || true
                            git -C "$WORKSPACE" commit -m "backend $rw_lang: gate pass" 2>/dev/null || true
                          else
                            echo "[$(date +%FT%T)] $rw_lang: harness edits regress the core corpus — NOT committing" >> "$LOG"
                          fi
                        else
                          git -C "$WORKSPACE" add $changes 2>/dev/null || true
                          git -C "$WORKSPACE" commit -m "backend $rw_lang: gate pass" 2>/dev/null || true
                        fi
                      fi
                      echo "[$(date +%FT%T)] $rw_lang: gate GREEN" >> "$LOG"

                      # ── GREEN GATE != WORK DONE (2026-10-09) ─────────────
                      # A green gate means the corpus renders and the STUB
                      # gate is satisfied. For a backend whose runtime is
                      # namespaced away from `sh2_*`, the stub count cannot
                      # see its delegations at all — so green coexists with a
                      # large runtime footprint. The C backend sat at 30,392
                      # `_sh_*` calls (54/file, the worst of any backend)
                      # while reporting GREEN, and the loop simply re-gated
                      # every 60s and never asked the model to reduce them,
                      # because the runtime prompt exists only on the RED
                      # path. The metric was measured and never acted on.
                      #
                      # So: measure, and if the count is above budget, take
                      # the same AI fix path as a red gate would — one
                      # invocation, then fall through to the normal sleep.
                      # Bounded by rt_reduce_cooldown_s so a backend that
                      # cannot move its number cannot spin on it.
                      #
                      # Disabled by setting SH2_RT_BUDGET=0 (back to "green
                      # means done"), and skipped while a core request from
                      # this language is pending (that work comes first).
                      _rt_budget="${rw_rt_budget:-0}"
                      if [ "$_rt_budget" -gt 0 ] 2>/dev/null; then
                        _rt_cool="${rw_rt_cooldown_s:-900}"
                        _rt_last="$WORKSPACE/.rt_last_reduce_$rw_lang"
                        _rt_now=$(date +%s)
                        _rt_prev=$(cat "$_rt_last" 2>/dev/null || echo 0)
                        _rt_age=$(( _rt_now - _rt_prev ))
                        # Fresh measurement (the gate just re-rendered, so a
                        # stale tsv here is the exact vacuous-reading trap).
                        if timeout 300 bash "$WORKSPACE/harness/backend_runtime_metric.sh" "$rw_lang" >> "$LOG" 2>&1; then
                          _rt_now_total=$(awk -F'\t' '$1=="total"{print $2; exit}' \
                            "$WORKSPACE/sh2perl/backends/$rw_lang/.rt_metric.tsv" 2>/dev/null || echo 0)
                          _rt_now_total=${_rt_now_total:-0}
                          if [ "$_rt_now_total" -gt "$_rt_budget" ] 2>/dev/null && [ "$_rt_age" -ge "$_rt_cool" ]; then
                            echo "[$(date +%FT%T)] $rw_lang: gate GREEN but runtime delegation $_rt_now_total > budget $_rt_budget — invoking AI to lower it natively" >> "$LOG"
                            date +%s > "$_rt_last"
                            bash "$WORKSPACE/setup_backends.sh" --pi-fix-runtime "$rw_lang" >> "$LOG" 2>&1 || true
                            # COMMIT, do not leave it dirty. The handler asks
                            # the model to commit, but a model that edits and
                            # exits without committing loses the work to the
                            # next stash sweep — observed 2026-10-09, when a
                            # concurrent loop stashed an entire working tree
                            # mid-session. The green-gate path above stages and
                            # commits for the same reason; do it here too, and
                            # verify the corpus BEFORE committing (a runtime
                            # lowering that regresses the corpus is not a win).
                            _rt_changes=$(git -C "$WORKSPACE" status --porcelain 2>/dev/null \
                                      | awk '/^.. /{print $2}' \
                                      | awk -v d="${rw_dir#$WORKSPACE/}" '$0 ~ "^"d"/" || $0 ~ /^harness\//' || true)
                            if [ -n "$_rt_changes" ]; then
                              if (cd "$WORKSPACE" && perl fail-estree --gate >/dev/null 2>&1); then
                                git -C "$WORKSPACE" add $_rt_changes 2>/dev/null || true
                                git -C "$WORKSPACE" commit -m "backend $rw_lang: reduce runtime delegation" 2>/dev/null || true
                                echo "[$(date +%FT%T)] $rw_lang: committed runtime-reduction edit" >> "$LOG"
                              else
                                echo "[$(date +%FT%T)] $rw_lang: runtime-reduction edit regresses the core corpus — NOT committing (left dirty for review)" >> "$LOG"
                              fi
                            fi
                          elif [ "$_rt_now_total" -gt "$_rt_budget" ] 2>/dev/null; then
                            echo "[$(date +%FT%T)] $rw_lang: runtime delegation $_rt_now_total > budget $_rt_budget, but last reduce was ${_rt_age}s ago (< ${_rt_cool}s) — waiting" >> "$LOG"
                          else
                            echo "[$(date +%FT%T)] $rw_lang: runtime delegation $_rt_now_total <= budget $_rt_budget — nothing to reduce" >> "$LOG"
                          fi
                        else
                          echo "[$(date +%FT%T)] $rw_lang: runtime metric measurement FAILED — not acting on a number we could not read" >> "$LOG"
                        fi
                      fi
                    else
                      # Only this generation's lines: see GENERATION MARKER
                      # above (a quiet log keeps dead generations in a bare
                      # tail window). If the log rotated under us the marker
                      # overshoots and the tail is empty — correctly read as
                      # "no failure yet", i.e. gate fresh.
                      if tail -n +"$((rw_log_mark + 1))" "$LOG" 2>/dev/null | command grep -q "core build FAILED"; then
                        # shared-CORE build break — the estree worker owns
                        # the core and edits it constantly. Never grind
                        # against a state that is mid-edit AND uncompilable
                        # on a hot timer; wait for a core the gate can use.
                        # The gate needs a CORE THAT BUILDS, not a core that is
                        # clean — so wait for EITHER. The tree being dirty only
                        # means the WIP is unverified; whether it COMPILES is
                        # a separate question, and the one that decides the
                        # gate. Measured 2026-09-30: a core dirty on
                        # estree.rs + ir.rs + perl_generator_fixed.rs built
                        # clean in 2m11s (0 errors, 45 warnings), so gating on
                        # cleanliness made the backend wait on a property it
                        # never used.
                        #
                        # @generated FILES ARE NOT DIRT (operator, 2026-10-10).
                        # build.rs rewrites handler mod.rs lists in readdir
                        # order with no sort, so they churn on ANY directory
                        # change (a new handler file, a fresh checkout on
                        # another fs) with zero human intent behind them — and
                        # the next build overwrites them anyway, so waiting on
                        # them can never converge. Measured: this class of
                        # dirt trapped every backend worker fleet-wide (plus
                        # the remote go worker, whose tree nothing else had
                        # touched). A NEW handler .rs still shows as ?? and
                        # still trips the wait — that is the real signal. The
                        # permanent cure (sorting generation in build.rs) is
                        # filed as a core-request; this filter is the
                        # unblocking that needs no core touch.
                        _db_raw=$(git -C "$SUB" status --porcelain -- src/ Cargo.toml 2>/dev/null || true)
                        _db_dirty=$(printf '%s\n' "$_db_raw" | while IFS= read -r _line; do
                          [ -n "$_line" ] || continue
                          # porcelain: 'XY PATH' / 'XY ORIG -> NEW' (rename)
                          _p=${_line#?? }
                          case "$_p" in *' -> '*) _p=${_p#* -> };; esac
                          # untracked dir (trailing /): conservative, keep
                          case "$_p" in */) printf '%s\n' "$_line"; continue;; esac
                          _f="$SUB/$_p"
                          if [ -f "$_f" ]; then
                            case "$(head -1 "$_f" 2>/dev/null)" in
                              '// @generated by build.rs'*) continue ;;
                            esac
                          fi
                          printf '%s\n' "$_line"
                        done) || true
                        #
                        # The probe costs one build attempt, which is what the
                        # gate does anyway on wake. It goes through
                        # build-lock.sh so it queues like every other core
                        # build instead of racing the estree worker's.
                        if [ -n "$_db_dirty" ]; then
                          echo "[$(date +%FT%T)] $rw_lang: core mid-edit (estree-worker WIP) — waiting for a clean-or-building core (max ${CORE_DIRTY_WAIT_S}s)" >> "$LOG"
                          core_waited=0
                          while [ "$core_waited" -lt "$CORE_DIRTY_WAIT_S" ]; do
                            if [ -z "$(git -C "$SUB" status --porcelain -- src/ Cargo.toml 2>/dev/null)" ]; then
                              echo "[$(date +%FT%T)] $rw_lang: core tree clean — retrying the gate" >> "$LOG"
                              break
                            fi
                            # BUILDABILITY PROBE. Bounded and fail-open: a
                            # probe that fails for an unrelated reason (the
                            # lock, the box) must not be read as "still
                            # editing" — it only ever ends the wait when it
                            # SUCCEEDS.
                            #
                            # The probe's LOCK WAIT is bounded to the time
                            # left in this loop's own budget. Without it the
                            # probe inherits build-lock.sh's 1800s backend
                            # default, which is TWICE the 900s the loop is
                            # allowed in total: one probe queued behind the
                            # estree worker's core build could not return
                            # before the budget had already expired, so the
                            # loop never completed a cycle and could only
                            # ever fall through to the trap. Measured
                            # 2026-10-01 — all four backend workers logged
                            # "probe failed" every 60s for 15 straight
                            # minutes and then trapped, while the core
                            # compiled clean in 60s. The log never said the
                            # lock, not the code, was what the probe lost to.
                            probe_timeout=$(( CORE_DIRTY_WAIT_S - core_waited ))
                            [ "$probe_timeout" -lt 60 ] && probe_timeout=60
                            if "$ROOT/harness/build-lock.sh" --role backend --timeout "$probe_timeout" -- \
                                 cargo build --manifest-path "$ROOT/otranspilerl/Cargo.toml" \
                                 --bin otranspilerl-cli >> "$LOG" 2>&1; then
                              echo "[$(date +%FT%T)] $rw_lang: core dirty but COMPILES (buildable, WIP unverified) — retrying the gate now rather than waiting out the WIP" >> "$LOG"
                              break
                            fi
                            echo "[$(date +%FT%T)] $rw_lang: core dirty and not yet building (probe failed) — waited ${core_waited}s of ${CORE_DIRTY_WAIT_S}" >> "$LOG"
                            sleep 60
                            core_waited=$((core_waited + 60))
                          done
                          if [ "$core_waited" -ge "$CORE_DIRTY_WAIT_S" ]; then
                            echo "[$(date +%FT%T)] $rw_lang: core still dirty+unbuildable after ${CORE_DIRTY_WAIT_S}s — trapping to a core-request" >> "$LOG"
                            bash "$WORKSPACE/setup_backends.sh" --worker-trapped "$rw_lang" backend >> "$LOG" 2>&1 || true
                          fi
                        else
                          # tree clean but the build still fails = COMMITTED
                          # HEAD is broken (a widened-gate gap) — the estree
                          # worker must fix it; trap to a core-request.
                          echo "[$(date +%FT%T)] $rw_lang: COMMITTED core build break — trapping to a core-request" >> "$LOG"
                          bash "$WORKSPACE/setup_backends.sh" --worker-trapped "$rw_lang" backend >> "$LOG" 2>&1 || true
                        fi
                        continue
                      fi
                      fail_count=$((fail_count+1))
                      echo "[$(date +%FT%T)] $rw_lang: gate FAILED ($fail_count/3) — invoking AI ($WORKER_CLI/$WORKER_MODEL, scoped)" >> "$LOG"
                      # Snapshot the log length so the quota test below reads
                      # ONLY what this attempt appends. Grepping the whole log
                      # is wrong twice over: the 48 historical 429s already in
                      # the perl worker's log would suppress every FUTURE trap
                      # (including a genuine build break) for the life of the
                      # worker, and the c log's one incidental match is the
                      # phrase "rate limit" inside a tool result, not an
                      # error. A whole-file grep cannot tell either from a
                      # real quota wall.
                      _pre_off=$(wc -c < "$LOG" 2>/dev/null || echo 0)
                      bash "$WORKSPACE/setup_backends.sh" --pi-fix-backend "$rw_lang" 2>> "$LOG" || true
                      # ── QUOTA IS NOT A BUILD FAILURE ──────────────────────
                      # A provider quota wall and a broken build are OPPOSITE
                      # conditions, and this loop used to treat them as the
                      # same one. It escalated on `fail_count >= 3` with no
                      # look at WHY the three attempts failed, so a run of
                      # HTTP 429s (a provider rate limit, retriable in
                      # minutes) marked the worker TRAPPED and parked it on
                      # core-requests/sleeping-<lang> indefinitely. Observed
                      # 2026-09-29: the perl worker hit 429s, went TRAPPED at
                      # 13:23, and slept 6.5h through 20 restarts of the box,
                      # while the gate it was "trapped" on never once failed
                      # to build. The trap is meant for a build that cannot
                      # be fixed in-scope; a quota wall needs a cooldown, not
                      # a core-request and a sleep.
                      #
                      # Detection reads only the bytes this attempt added.
                      # --pi-fix-backend always exits 0, so log text is the
                      # only available signal. The READ and the patterns both
                      # live in harness/quota-trap-signal.sh, where they are
                      # testable (harness/test_quota_trap_signal.sh).
                      #
                      # 2026-10-25 (go worker) — THE READ WAS BROKEN, not just
                      # the pattern list. This used to be
                      #   tail -c "+N" "$LOG" | grep -qE '<patterns>' && _quota_hit=1
                      # under `set -euo pipefail`: `grep -q` exits at the first
                      # match, `tail` dies on EPIPE with megabytes still to
                      # write, and pipefail turned the pipeline into 141, so
                      # the `&&` never ran. Measured 1 KB -> 0, 2 MB -> 141.
                      # The go attempt's window was 3.6 MB and contained 11
                      # quota matches; the check reported none, the counter
                      # reached 3 and the worker trapped on a build break that
                      # did not exist (core and worktree both built clean).
                      # Small historical windows are why it ever fired before.
                      # A detector that can only say "no" is worse than none.
                      _quota_hit=0
                      if "$ROOT/harness/quota-trap-signal.sh" "$LOG" "$_pre_off"; then
                        _quota_hit=1
                      fi
                      if [ "$_quota_hit" = "1" ]; then
                        echo "[$(date +%FT%T)] $rw_lang: gate red but this attempt's AI calls were QUOTA/429-blocked (not a build failure) — NOT trapping; cooling down ${rw_quota_cooldown_s}s" >> "$LOG"
                        # Reset the counter: these attempts never exercised
                        # the build, so they say nothing about whether the
                        # gate is fixable. Leaving it at 3 would trap the
                        # worker on the very next red gate.
                        fail_count=0
                        sleep "$rw_quota_cooldown_s"
                        continue
                      fi
                      if [ "$fail_count" -ge 3 ]; then
                        echo "[$(date +%FT%T)] $rw_lang: TRAPPED — escalating and backing off 30 min" >> "$LOG"
                        bash "$WORKSPACE/setup_backends.sh" --worker-trapped "$rw_lang" backend >> "$LOG" 2>&1 || true
                        git -C "$rw_dir" stash -q 2>/dev/null || true
                        fail_count=0
                        for ((_i = 1; _i <= 30; _i++)); do
                          [ -f "$WORKSPACE/.leases/$rw_lang" ] && { echo "[$(date +%FT%T)] $rw_lang: leased during backoff — yielding" >> "$LOG"; sleep 300; continue 2; }
                          sleep 60
                        done
                      fi
                    fi
                    sleep 300
                  done
                  ;;
  --wait)          # public: wait for load + RAM, then exit 0. Workers use this
                  # before heavy ops. Args: [load_thr] [load_poll] [load_max]
                  # [ram_min_free] [ram_max_swap] [ram_poll] [ram_max]
                  shift
                  wait_for_load "${1:-1.5}" "${2:-60}" "${3:-1800}" || true
                  wait_for_ram "${4:-2048}" "${5:-0.5}" "${6:-30}" "${7:-1800}" || true
                  exit 0 ;;
  --pi-fix-runtime) # internal: invoked by the GREEN-gate path when the
                  # backend's runtime-delegation count is above budget.
                  # Same AI machinery as --pi-fix-backend, but the task is
                  # "lower these constructs NATIVELY", not "fix a red gate".
                  # WHY THIS EXISTS (2026-10-09): the runtime metric was
                  # measured and reported to the model only on the RED path,
                  # so a backend with a GREEN gate but a large runtime
                  # footprint was never asked to reduce it — the C backend sat
                  # at 30,392 `_sh_*` calls (54/file) while reporting GREEN and
                  # re-gating every 60s. Green means "the corpus renders and
                  # the stub gate is satisfied", which for a namespaced
                  # runtime is NOT the same as "native".
                  # Usage: setup_backends.sh --pi-fix-runtime <lang>
                  shift; fix_lang="$1"
                  fix_dir="$BT/$fix_lang"; fix_log="$WORKSPACE/loop-backend-$fix_lang.log"
                  # Rotation bypass (operator, 2026-10-10): see --run-backend-worker.
                  if [ -z "${WORKER_ROTATE_OFF:-}" ]; then
                    case "$fix_lang" in
                      rust|c|fish|zsh) export WORKER_ROTATE_WORKER="$fix_lang" ;;
                    esac
                  else
                    export WORKER_ROTATE_WORKER=""
                  fi
                  # Re-read the metric AT PROMPT TIME so the number the model
                  # is told is the number that is true now.
                  rt_total=""; rt_files=""; rt_seam=""
                  _rt_tsv="$WORKSPACE/sh2perl/backends/$fix_lang/.rt_metric.tsv"
                  if [ -f "$_rt_tsv" ]; then
                    rt_total=$(awk -F'\t' '$1=="total"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                    rt_files=$(awk -F'\t' '$1=="files"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                    rt_seam=$(awk -F'\t' '$1=="seam"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                  fi
                  {
                    printf 'The %s backend in %s has a GREEN gate but still delegates heavily to its runtime helper.\n\n' "$fix_lang" "$fix_dir"
                    printf 'THIS IS NOT A BUILD FAILURE. The gate passes; do not look for a broken build. The task is idiomaticity: replace runtime-helper calls with real target-language constructs.\n'
                    if [ -n "$rt_total" ]; then
                      printf 'Runtime delegation NOW: %s calls over %s corpus files (%s per file), namespace `%s`.\n' \
                        "$rt_total" "${rt_files:-?}" "$(( ${rt_total:-0} / ${rt_files:-1} ))" "${rt_seam:-<unknown>}"
                      printf 'Reduce that number by lowering constructs NATIVELY in %s instead of delegating to the runtime helper. It is the ONLY signal that moves when you replace a runtime call with real target code.\n' "$fix_lang"
                    fi
                    printf 'Re-measure with:  harness/backend_runtime_metric.sh %s   (writes sh2perl/backends/%s/.rt_metric.tsv)\n' "$fix_lang" "$fix_lang"
                    printf 'CAVEAT: this count measures how big the runtime API is, so it is NOT a quality ranking and totals are NOT comparable across backends. It can also fall by routing MORE work into one bulk helper — a legitimate lowering, but not more idiomatic. Prefer lowering a construct the runtime handles one call at a time; do not answer the metric by adding a bulk helper.\n'
                    printf 'Shared core (DO NOT TOUCH): sh2perl/src/shir.rs, sh2perl/src/ir.rs, sh2perl/src/estree.rs, sh2perl/src/parser/\n'
                    printf 'You may create or edit files inside backends/%s/ and harness/.\n' "$fix_lang"
                    printf 'If a SHARED-CORE change is required to lower a construct, APPEND a structured request to core-requests/%s-<timestamp>.md per core-requests/README.md and exit 0. Do NOT touch the core.\n' "$fix_lang"
                    printf '\nWhen done: make the gate STILL green (it must not regress) and commit.\n'
                  } > /tmp/pi-fix-runtime-$$
                  wait_for_ram 2048 0.5 30 600 || true
                  if ! quota_ok "worker"; then
                    echo "[quota-gate] QUOTA-BLOCKED — skipping runtime-reduction AI" >> "$fix_log" 2>/dev/null || true
                    exit 0
                  fi
                  invoke_ai_with_backoff /tmp/pi-fix-runtime-$$ "$fix_log" || true
                  rm -f /tmp/pi-fix-runtime-$$
                  exit 0 ;;
  --pi-fix-backend) # internal: invoked by the per-worktree backend worker
                  # when its build FAILS. Uses WORKER_CLI/WORKER_MODEL
                  # with exponential backoff. Scoped to backends/<lang>/ + harness/*.
                  # Usage: setup_backends.sh --pi-fix-backend <lang>
                  shift; fix_lang="$1"
                  fix_dir="$BT/$fix_lang"; fix_log="$WORKSPACE/loop-backend-$fix_lang.log"
                  # Model rotation: THIS process is the one that actually runs
                  # the AI (the worker loop shells out to --pi-fix-backend, so
                  # an export made in --run-backend-worker is not inherited
                  # here). Group A of the four-hour rotation is the two
                  # sh2-native backends; routing here sends the fix through
                  # harness/ai_invoke.py, which picks the phase's model, applies
                  # the Laguna daily-quota fallback, and records token usage.
                  # Rotation bypass (operator, 2026-10-10): see --run-backend-worker.
                  if [ -z "${WORKER_ROTATE_OFF:-}" ]; then
                    case "$fix_lang" in
                      rust|c|fish|zsh) export WORKER_ROTATE_WORKER="$fix_lang" ;;
                    esac
                  else
                    export WORKER_ROTATE_WORKER=""
                  fi
                  # ── IDIOMATICITY: the REAL progress metric ──────────────
                  # The sentence below used to say "the stub/TODO count is
                  # the progress metric". That is a VACUOUS metric for this
                  # backend: the gate's stub pattern is
                  #   grep -cE 'TODO\(unsupported\)|sh2[A-Za-z_0-9]+\('
                  # which sees the `sh2_*` namespace ONLY. This backend's
                  # runtime is `_sh_*`, so the pattern is blind to it and the
                  # gate reports "0 stubs" for a render that calls its runtime
                  # 29103 times. A green gate therefore does NOT mean native.
                  #
                  # The measurement that does mean it is
                  # harness/backend_runtime_metric.sh, which counts THIS
                  # backend's own seam over the corpus and writes
                  # <tree>/.rt_metric.tsv (the same file progress.sh reads).
                  # Read it at prompt-construction time so the worker is told
                  # the current number instead of being told to watch a metric
                  # that cannot move.
                  rt_total=""; rt_files=""; rt_seam=""
                  _rt_tsv="$WORKSPACE/sh2perl/backends/$fix_lang/.rt_metric.tsv"
                  if [ -f "$_rt_tsv" ]; then
                    rt_total=$(awk -F'\t' '$1=="total"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                    rt_files=$(awk -F'\t' '$1=="files"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                    rt_seam=$(awk -F'\t' '$1=="seam"{print $2; exit}' "$_rt_tsv" 2>/dev/null || true)
                  fi
                  {
                    printf 'The %s backend in %s is failing to build.\n\n' "$fix_lang" "$fix_dir"
                    printf 'Tail of the build log (%s):\n' "$fix_log"
                    # THE GATE'S DIAGNOSTICS, NOT THE AI'S OWN CHATTER.
                    #
                    # These logs are written by THREE producers at once: the
                    # gate (human lines like "backend gate: 307/652 ..."), the
                    # AI CLI (cmd's JSON event stream, which is most of the
                    # BYTES), and this script. A raw `tail -50` therefore hands
                    # the model ~42/49 lines of its own tool-call JSON and only
                    # ~2 lines of actual result — measured on
                    # loop-backend-perl.log 2026-10-09 — and the build error is
                    # usually not in it at all. Worse, that JSON carries OLD
                    # turns, so the model reads stale history as current state.
                    #
                    # So filter to the shapes the gate and the supervisors
                    # actually emit: the gate summary, its `fails:` list, its
                    # per-example `[lang]` lines, and timestamped lifecycle
                    # lines. JSON is dropped. Same line-shape approach as the
                    # quota detection below, and for the same reason: the only
                    # reliable signal is in the text, not the exit code.
                    _gate_tail=$(tail -400 "$fix_log" 2>/dev/null \
                      | command grep -aE '^\[[0-9]{4}-[0-9]{2}-[0-9]{2}T|^  \['"${fix_lang}"'\]|^ *'"${fix_lang}"'[^ ]* (backend )?gate:|^fails:|build FAILED|^error(\[|:)|^warning:' \
                      | tail -40 || true)
                    if [ -n "$_gate_tail" ]; then
                      printf '%s\n' "$_gate_tail"
                    else
                      printf '(no gate diagnostics in the last 400 log lines — see %s)\n' "$fix_log"
                    fi
                    printf '\nThe shIR (A1) contract is the source of truth. Render the %s backend in idiomatic %s.\n' "$fix_lang" "$fix_lang"
                    printf 'The backend gate needs a RENDERER ENTRY in the worktree: wire a --shir-in-%s flag into the worktree''s cli/src/lib.rs argument dispatch (mirroring the --shir-in-perl/--shir-in-estree branches; takes shIR JSON on stdin via `-`) or add a %s_backend bin taking the .sh file (the c backend''s pattern). The gate probes the flag before the corpus loop — no flag, no bin = the gate stays red.\n' "$fix_lang" "$fix_lang"
                    printf 'STUB GATE: the gate FAILS any file whose output contains sh2.* stub calls (sh2_exec()/sh2GetVar()/...) or TODO(unsupported) markers.\n'
                    if [ -n "$rt_total" ]; then
                      printf '\nYOUR REAL PROGRESS METRIC — RUNTIME DELEGATION, NOT STUBS. This backend'"'"'s gate reports "0 stubs" and is GREEN, but that 0 is VACUOUS: the stub pattern is `sh2[A-Za-z_0-9]+\\(` and this backend'"'"'s runtime namespace is `%s`, which it cannot see. The number that actually measures how native your lowering is:\n' "${rt_seam:-<seam unknown>}"
                      printf '    %s runtime calls over %s corpus files (%s per file)\n' "$rt_total" "${rt_files:-?}" "$(( ${rt_total:-0} / ${rt_files:-1} ))"
                      printf 'Reduce it by lowering constructs NATIVELY in %s instead of delegating to the runtime helper. It is the ONLY signal that moves when you replace a runtime call with real target code — the stub count cannot move at all for this backend, which is why a green gate has been coexisting with %s delegations.\n' "$fix_lang" "$rt_total"
                      printf 'Re-measure with:  harness/backend_runtime_metric.sh %s   (writes sh2perl/backends/%s/.rt_metric.tsv)\n' "$fix_lang" "$fix_lang"
                      printf 'CAVEAT, and it matters when you choose what to rewrite: this count measures how big the runtime API is, so it is NOT a quality ranking and the totals are NOT comparable across backends. It can also fall by routing MORE work into one bulk helper — which is a legitimate lowering but is not more idiomatic. Prefer lowering a construct the runtime handles one call at a time; do not answer the metric by adding a bulk helper.\n'
                    else
                      printf '\nYOUR REAL PROGRESS METRIC — RUNTIME DELEGATION, NOT STUBS. The gate'"'"'s stub pattern is `sh2[A-Za-z_0-9]+\\(`, which only sees the `sh2_*` namespace; if your runtime is named anything else (this backend'"'"'s is), that 0 is VACUOUS and a green gate does NOT mean native. Measure your own namespace:  harness/backend_runtime_metric.sh %s   (writes sh2perl/backends/%s/.rt_metric.tsv), then reduce that count by lowering constructs natively.\n' "$fix_lang" "$fix_lang"
                    fi
                    printf '\nCONCRETE RECIPE (the C backend''s PROVEN pattern — mirror it, do not reinvent):\n'
                    printf '  1. RENDERER: a library fn `shir_to_%s(&IrProgram) -> String` walking the ShIR nodes —\n' "$fix_lang"
                    printf '     read the reference: `git -C backends/c show backend/c:src/c_backend.rs` — the C\n'
                    printf '     renderer consumes the IR in-process, uses the A2 var_types verdicts (Int ->\n'
                    printf '     the target''s int type, Str -> its string, missing -> the runtime store), and\n'
                    printf '     emits a compile-able sh2.* stub or a /* TODO */ marker for anything outside\n'
                    printf '     the lowable subset — the output ALWAYS compiles.\n'
                    printf '  2. ENTRY: shir_render --target %s — the generic core-crate bin; the gate probes it.\n' "$fix_lang"
                    printf '     (A %s_backend bin taking the .sh file directly is the alternative.)\n' "$fix_lang"
                    printf '  3. BOOTSTRAP ORDER: get the gate GREEN on the MINIMAL subset FIRST (Output +\n'
                    printf '     Assign only — the corpus loop starts tiny), then grow (If/While/arith/test).\n'
                    printf '     Never aim for the whole corpus in one shot — land the first green, commit,\n'
                    printf '     then extend.\n'
                    printf '  4. RUNTIME: the per-language sh2.* port comes AFTER the renderer is green\n'
                    printf '     (backends/c/docs/backend-c-core-needs.md section 7 table). Stubs are fine\n'
                    printf '     for the first green.\n'
                    printf 'Shared core (DO NOT TOUCH): sh2perl/src/shir.rs, sh2perl/src/ir.rs, sh2perl/src/estree.rs, sh2perl/src/parser/\n'
                    printf 'You may create or edit files inside backends/%s/ and harness/.\n' "$fix_lang"
                    printf 'If a SHARED-CORE change is required (shIR node, deserializer, contract field, parser fix) to fix this, APPEND a structured request to core-requests/%s-<timestamp>.md per core-requests/README.md (NEED / WHY / MINIMAL-CORE-CHANGE / FAILING-CASE) and exit 0. Do NOT touch the core — the estree worker implements core requests.\n' "$fix_lang"
                  } > /tmp/pi-fix-prompt-$$
                  # RAM gate (fail-open, up to 10 min): don't start while RAM is tight
                  wait_for_ram 2048 0.5 30 600 || true
                  if ! quota_ok "worker"; then
                    echo "[quota-gate] QUOTA-BLOCKED — skipping AI" >> "$fix_log" 2>/dev/null || true
                    exit 0
                  fi
                  invoke_ai_with_backoff /tmp/pi-fix-prompt-$$ "$fix_log" || true
                  rm -f /tmp/pi-fix-prompt-$$
                  exit 0 ;;
  --pi-fix-frontend) # internal: invoked by the per-frontend worker
                  # when its build FAILS. Uses WORKER_CLI/WORKER_MODEL
                  # with exponential backoff.
                  # Usage: setup_backends.sh --pi-fix-frontend <name>
                  shift; fix_name="$1"
                  fix_dir="$FT/$fix_name"; fix_log="$WORKSPACE/loop-frontend-$fix_name.log"
                  # NO SUCH FRONTEND → NO SUCH BUILD. The dispatch prompt
                  # names $fix_dir without ever checking it exists, and the
                  # prompt's own output is tee'd into $fix_log — the file the
                  # prompt hands the model as "the build log". For a name
                  # with no directory (the sh2perl row: the shared sh corpus
                  # driven through the core otranspilerl-cli, escalated on a
                  # core emit refusal) the prompt describes a build that has
                  # never run, the model writes that finding into the log,
                  # and the next session is handed the previous sessions'
                  # transcript as gate diagnostics. Measured 2026-10-12:
                  # loop-frontend-sh2perl.log = 9.5 MB / 835 session banners
                  # / 830 pir-debug lines and zero gate diagnostics. Refuse
                  # at the source; a real core defect reaches the core
                  # through the documented channels, not this prompt.
                  if [ ! -d "$fix_dir" ]; then
                    {
                      echo "[$(date +%FT%T)] --pi-fix-frontend $fix_name: REFUSED — $fix_dir does not exist."
                      echo "  This name is not a buildable frontend (no frontends/$fix_name/ dir, no run_frontend_worker.sh)."
                      echo "  A core emit refusal on a shared corpus is a core/contract signal, not a frontend build failure."
                      echo "  No AI session started; nothing was written to $fix_log."
                    } >> "$WORKSPACE/loop-frontend-dispatch-refused.log" 2>/dev/null || true
                    exit 0
                  fi
                  {
                    printf 'The %s frontend in %s is failing to build.\n\n' "$fix_name" "$fix_dir"
                    printf 'Tail of the build log (%s):\n' "$fix_log"
                    # THE GATE'S DIAGNOSTICS, NOT THE AI'S OWN CHATTER.
                    #
                    # These logs are written by THREE producers at once: the
                    # gate (human lines like "backend gate: 307/652 ..."), the
                    # AI CLI (cmd's JSON event stream, which is most of the
                    # BYTES), and this script. A raw `tail -50` therefore hands
                    # the model ~42/49 lines of its own tool-call JSON and only
                    # ~2 lines of actual result — measured on
                    # loop-backend-perl.log 2026-10-09 — and the build error is
                    # usually not in it at all. Worse, that JSON carries OLD
                    # turns, so the model reads stale history as current state.
                    #
                    # So filter to the shapes the gate and the supervisors
                    # actually emit: the gate summary, its `fails:` list, its
                    # per-example `[lang]` lines, and timestamped lifecycle
                    # lines. JSON is dropped. Same line-shape approach as the
                    # quota detection below, and for the same reason: the only
                    # reliable signal is in the text, not the exit code.
                    _gate_tail=$(tail -400 "$fix_log" 2>/dev/null \
                      | command grep -aE '^\[[0-9]{4}-[0-9]{2}-[0-9]{2}T|^  \['"${fix_name}"'\]|^ *'"${fix_name}"'[^ ]* (backend )?gate:|^fails:|build FAILED|^error(\[|:)|^warning:' \
                      | tail -40 || true)
                    if [ -n "$_gate_tail" ]; then
                      printf '%s\n' "$_gate_tail"
                    else
                      printf '(no gate diagnostics in the last 400 log lines — see %s)\n' "$fix_log"
                    fi
                    printf '\nThe shIR (A1) contract is the source of truth (sh2perl/src/shir_json.rs). Parse the %s source language, emit the A1 shIR JSON byte-identical to the core frontend.\n' "$fix_name"
                    printf 'Shared core (DO NOT TOUCH): sh2perl/src/shir.rs, sh2perl/src/ir.rs, sh2perl/src/estree.rs, sh2perl/src/parser/\n'
                    printf 'You may create or edit files inside frontends/%s/ and harness/.\n' "$fix_name"
                    if [ "$fix_name" = "cpp-sh-go" ]; then
                      printf 'C++-surface only: you may edit THIS dir. c-sh-go-owned code (frontends/c-sh-go/*) is single-owner — if a fix needs a SHARED-LOWERING change there, APPEND a structured request to c-requests/%s-<timestamp>.md per c-requests/README.md (NEED / WHY / MINIMAL-C-CHANGE / FAILING-CASE / VALIDATION) and exit 0. Do NOT touch c-sh-go-owned files — the c-sh-go worker implements c-requests.\n' "$fix_name"
                    elif [ "$fix_name" = "c-sh-go" ]; then
                      printf 'You are the OWNER of the shared C lowering and the c-requests implementer. If c-requests/*.md (not in done/) exist, implement them FIRST; acceptance = make test AND the request VALIDATION target both green; then move them to c-requests/done/.\n'
                    fi
                    printf 'If a SHARED-CORE change is required (shIR node, deserializer, contract field, parser fix) to fix this, APPEND a structured request to core-requests/%s-<timestamp>.md per core-requests/README.md (NEED / WHY / MINIMAL-CORE-CHANGE / FAILING-CASE) and exit 0. Do NOT touch the core — the estree worker implements core requests.\n' "$fix_name"
                  } > /tmp/pi-fix-prompt-$$
                  # RAM gate (fail-open, up to 10 min): don't start while RAM is tight
                  wait_for_ram 2048 0.5 30 600 || true
                  if ! quota_ok "worker"; then
                    echo "[quota-gate] QUOTA-BLOCKED — skipping AI" >> "$fix_log" 2>/dev/null || true
                    exit 0
                  fi
                  invoke_ai_with_backoff /tmp/pi-fix-prompt-$$ "$fix_log" || true
                  rm -f /tmp/pi-fix-prompt-$$
                  exit 0 ;;
  --pi-coverage-example) # internal: invoked by a frontend worker after a
                  # GREEN gate when its parser node coverage is incomplete
                  # (worker-coverage-step.sh). pi creates ONE testdata
                  # example exercising the uncovered node, scoped to
                  # frontends/<name>/testdata/. The worker's gate validates
                  # and commits (or discards) it.
                  # Usage: setup_backends.sh --pi-coverage-example <name> <gap> [refresh]
                  shift; cov_name="$1"; cov_gap="$2"; cov_refresh="${3:-0}"
                  cov_dir="$FT/$cov_name"; cov_log="$WORKSPACE/loop-frontend-$cov_name.log"
                  refresh_note=""
                  if [ "$cov_refresh" = 1 ]; then
                    refresh_note="$(cat <<'RNOTE'

RE-CHECK of a previously-refused construct: this was ledgered in
frontends/coverage/refused-<name>.txt as outside the subset, but the
frontend has grown since that judgment. RE-JUDGE against the CURRENT
frontend (FRONTEND.md / the parser source):
  - if it now EXPRESSES -> create ONE testdata example (this removes it
    from the refused ledger — the goal)
  - if it still refuses by design -> do NOT create the example; exit 0
    (it stays refused)
  - if it is an A1-contract gap -> escalate per below (the entry migrates
    from refused to core-pending)
RNOTE
)"
                  fi
                  {
                    cat <<EOF
Your frontend's gate is GREEN, but its testdata examples do not yet cover every parser node.
Uncovered parser construct: $cov_gap
$refresh_note

This may be an external-grammar rule (grammars-v4 / the POSIX subset /
PPI / tree-sitter node) that no testdata example exercises — a real
language construct, not an A1-emission node. Judge expressibility against
the frontend subset (FRONTEND.md) — THREE cases:
  - the frontend can express it -> create ONE testdata example
  - the frontend refuses it by design (the subset deliberately excludes
    it) -> do NOT create the example; exit 0
  - the construct is inexpressible because the A1 CONTRACT lacks a node /
    field (not a subset refusal — the frontend could express it if shIR
    had node X) -> do NOT create the example; APPEND a structured request
    to core-requests/<name>-<YYYYMMDD-HHMMSS>.md per core-requests/README.md
    (NEED / WHY / MINIMAL-CORE-CHANGE / FAILING-CASE) and exit 0. The
    estree worker implements core requests.

Create ONE new testdata example in $cov_dir/testdata/ that exercises this construct.

Constraints:
  - check the existing testdata/ files first — the construct must NOT already be covered
  - the example must be a minimal, valid $cov_name program the frontend EXPRESSES (it must EMIT, not refuse)
  - it must pass the gate: make test in $cov_dir (refusals + ingress acceptance + executed-stdout oracle)
  - name it t<NN>_<description>.<ext> following the existing testdata numbering
  - if the frontend REFUSES this construct by design (check FRONTEND.md / the parser source), do NOT create the example; exit 0

Edit surface: frontends/$cov_name/testdata/ (harness/* only if the oracle
needs it) and core-requests/ (escalation only — see above).
Shared core (DO NOT TOUCH): sh2perl/src/shir.rs, sh2perl/src/ir.rs,
sh2perl/src/estree.rs, sh2perl/src/parser/ — core changes go through
core-requests/, which the estree worker implements.
EOF
                  } > /tmp/pi-coverage-prompt-$$
                  wait_for_ram 2048 0.5 30 600 || true
                  if ! quota_ok "worker"; then
                    echo "[quota-gate] QUOTA-BLOCKED — skipping AI" >> "$fix_log" 2>/dev/null || true
                    exit 0
                  fi
                  invoke_ai_with_backoff /tmp/pi-coverage-prompt-$$ "$cov_log" || true
                  rm -f /tmp/pi-coverage-prompt-$$
                  exit 0 ;;
  --pi-fix-c-requests) # internal: the c-sh-go worker implements pending
                  # c-requests/ (cpp-sh-go -> c-sh-go shared-lowering
                  # requests, CPP_PLAN §4). Builds a prompt from the pending
                  # request files and runs pi scoped to frontends/c-sh-go/.
                  # The worker's own gate (make test) validates; on green it
                  # moves the requests to c-requests/done/.
                  c_reqdir="$WORKSPACE/c-requests"
                  c_pending=$(ls "$c_reqdir"/*.md 2>/dev/null | grep -v '/done/' || true)
                  if [ -z "$c_pending" ]; then
                    exit 0
                  fi
                  c_log="$WORKSPACE/loop-frontend-c-sh-go.log"
                  {
                    printf 'Implement the pending c-requests (cpp-sh-go -> the shared C lowering).\n\n'
                    for r in $c_pending; do
                      printf '===== %s =====\n' "$r"
                      cat "$r"
                      printf '\n'
                    done
                    printf 'You are the OWNER of frontends/c-sh-go/ (the shared C lowering) and the c-requests implementer.\n'
                    printf 'Acceptance = make test (the C corpus stays green) AND each request VALIDATION target (proves the feature works) — then the worker moves the requests to c-requests/done/.\n'
                    printf 'Shared core (DO NOT TOUCH): sh2perl/src/shir.rs, sh2perl/src/ir.rs, sh2perl/src/estree.rs, sh2perl/src/parser/\n'
                    printf 'If a SHARED-CORE change is required to satisfy a request, APPEND a structured request to core-requests/c-sh-go-<timestamp>.md per core-requests/README.md and exit 0.\n'
                  } > /tmp/pi-fix-c-requests-$$
                  wait_for_ram 2048 0.5 30 600 || true
                  if ! quota_ok "worker"; then
                    echo "[quota-gate] QUOTA-BLOCKED — skipping AI" >> "$fix_log" 2>/dev/null || true
                    exit 0
                  fi
                  invoke_ai_with_backoff /tmp/pi-fix-c-requests-$$ "$c_log" || true
                  rm -f /tmp/pi-fix-c-requests-$$
                  exit 0 ;;
  --backend-gate) # internal: the backend worker's progress signal. Render the
                  # shared corpus (sh2perl/examples/*.sh + frontend testdata)
                  # through THIS backend and report PASS/FAIL.
                  #   js, perl -> the WORKTREE renderers (--shir-in-js /
                  #          --shir-in-perl). perl renders perl text: the
                  #          stub gate + executed equivalence apply. js
                  #          renders the ESTree JSON contract (delegates to
                  #          the core's shir_to_estree_json) and is executed
                  #          through the harness's estree→js implementation
                  #          (estree-runner.mjs + the real sh2.* runtime).
                  #   scaffolds (c go python rust zig sh java) -> the WORKTREE must
                  #          have a renderer: shir_render --target <lang> (the
                  #          generic core-crate renderer bin, present in every
                  #          synced worktree) or a <lang>_backend bin (c's
                  #          pattern). Neither -> FAIL: the old `*) ok=1` was
                  #          vacuous (never failed, so the scaffold workers
                  #          idled at the shared commit).
                  # Usage: setup_backends.sh --backend-gate <lang>
                  shift; g_lang="$1"
                  g_wt="$BT/$g_lang"
                  g_otrans="$ROOT/otranspilerl/target/debug/otranspilerl-cli"   # the CORE A1 emitter (main tree)
                  g_bin="$g_wt/target/debug/shir_render"; g_flag=""; g_binmode=0; g_stubgate=0; g_eq=0
                  case "$g_lang" in
                    js|perl)
                      # production backends: consume the SHARED core binary
                      # (estree.rs / ir_to_perl live in the core) — the
                      # shared target is fine (only js/perl/main build it)
                      # the core owner (estree worker) edits src/ constantly
                      # — mid-edit windows are TRANSIENT build breaks; retry
                      # before giving up (this gate builds the shared
                      # main-checkout emitter, which the core worker churns).
                      core_build_ok=0
                      for try in 1 2 3; do
                        # the gate needs just the core A1 emitter
                        # (otranspilerl-cli, workspace crate) + the worktree's
                        # shir_render; building the whole workspace fails on
                        # the core owner's in-flight extra bins.
                        if "$ROOT/harness/build-lock.sh" --role backend -- cargo build --manifest-path "$ROOT/otranspilerl/Cargo.toml" --bin otranspilerl-cli >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                          core_build_ok=1; break
                        fi
                        echo "  [$g_lang] backend gate: core build attempt $try FAILED (estree-worker churn) — retrying in 20s" >> "$WORKSPACE/loop-backend-$g_lang.log"
                        sleep 20
                      done
                      if [ $core_build_ok -ne 1 ]; then
                        echo "  [$g_lang] backend gate: core build FAILED"; exit 1
                      fi
                      # js's + perl's renderers live in the WORKTREES (via
                      # their crate copies; the single-owner core files
                      # converge through --sync): the generic shir_render bin
                      # is the entry. Probe it like the scaffolds. (perl's worktree renderer — src/
                      # perl_backend.rs, shir_to_perl — renders the full ShIR
                      # vocabulary without panicking, unlike the shared
                      # core's legacy ir_to_perl which still has
                      # ESTree-path-only unreachable! arms; see
                      # core-requests/perl-*.md.)
                      if [ "$g_lang" = "js" ] || [ "$g_lang" = "perl" ]; then
                        if ! "$ROOT/harness/build-lock.sh" --role backend --share-target "$g_wt/target" -- cargo build --manifest-path "$g_wt/Cargo.toml" --bin shir_render >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                          echo "  [$g_lang] backend gate: worktree build FAILED"; exit 1
                        fi
                        g_bin="$g_wt/target/debug/shir_render"
                        g_flag="--target=$g_lang"
                        # probe: feed an invalid shIR JSON — the deserializer's
                        # "ShIR JSON ingress" marker proves the render path is
                        # wired. The probe is EXPECTED to exit 1 (ingress
                        # error), so it must stay inside an `if` condition —
                        # set -e would otherwise kill the gate.
                        if printf '%s' '{"contract_version":1,"imports":[],"requires":[],"stmts":[],"subs":[],"var_types":[],"stmt_lines":[]}' \
                          | "$g_bin" $g_flag - >/dev/null 2>/tmp/gate_probe_$$; then
                          : # probe rc=0 — fall through to the marker check
                        fi
                        if command grep -q "ShIR JSON ingress" /tmp/gate_probe_$$; then
                          : # flag confirmed
                        elif [ -x "$g_wt/target/debug/${g_lang}_backend" ]; then
                          g_binmode=1
                        else
                          rm -f /tmp/gate_probe_$$
                          echo "  [$g_lang] backend gate: NO RENDERER — sync the worktree (setup_backends.sh --sync) for the shir_render bin, or add a ${g_lang}_backend bin (c's pattern). The gate lands with the renderer."
                          exit 1
                        fi
                        rm -f /tmp/gate_probe_$$
                      fi
                      # perl: same gate as the scaffolds — the sh2.*/TODO
                      # stub check AND executed equivalence (its render is
                      # perl text; sh2.*/TODO markers are unfinished
                      # lowering).
                      # js: the renderer emits the ESTree JSON contract —
                      # sh2.* in the JSON are the REAL runtime namespace,
                      # not stubs, so the stub gate is OFF; equivalence
                      # runs the JSON through estree-runner.mjs (the
                      # harness's estree→js printer + sh2.* node runtime).
                      if [ "$g_lang" = "js" ]; then
                        g_stubgate=0; g_eq=1
                      else
                        g_stubgate=1; g_eq=1
                      fi
                      ;;
                    *)
                      # scaffolds (c go python rust zig sh java): PER-WORKTREE target
                      # CORE builds go through build-lock.sh (harness/) with the
                      # SHARED $SUB/target dir — the estree loop and all backend
                      # gates dedupe the core + its deps (PLAN §11.8; the old
                      # per-worktree target-core split existed to dodge cargo's
                      # "Blocking waiting for file lock" — the wrapper's
                      # priority lock replaces that workaround). Worktree
                      # builds keep their own $g_wt/target (their shir_render
                      # bin name is per-worktree).
                      if ! "$ROOT/harness/build-lock.sh" --role backend -- cargo build --manifest-path "$SUB/Cargo.toml" >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                        echo "  [$g_lang] backend gate: core build FAILED"; exit 1
                      fi
                      # build the worktree (the branch's core + its renderer;
                      # only the generic shir_render bin is needed)
                      if ! "$ROOT/harness/build-lock.sh" --role backend --share-target "$g_wt/target" -- cargo build --manifest-path "$g_wt/Cargo.toml" --bin shir_render >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                        echo "  [$g_lang] backend gate: worktree build FAILED"; exit 1
                      fi
                      g_bin="$g_wt/target/debug/shir_render"
                      g_flag="--target=$g_lang"
                      # probe: feed an invalid shIR JSON — the deserializer's
                      # "ShIR JSON ingress" marker proves the render path is
                      # wired into the worktree. The probe exits 1 by design
                      # (ingress error), so it MUST stay inside an `if`
                      # condition — set -e + pipefail would otherwise kill the
                      # whole gate before the corpus runs.
                      if printf '%s' '{"contract_version":1,"imports":[],"requires":[],"stmts":[],"subs":[],"var_types":[],"stmt_lines":[]}' \
                        | "$g_bin" $g_flag - >/dev/null 2>/tmp/gate_probe_$$; then
                        : # probe rc=0 — fall through to the marker check
                      fi
                      if command grep -q "ShIR JSON ingress" /tmp/gate_probe_$$; then
                        : # flag confirmed
                      elif [ -x "$g_wt/target/debug/${g_lang}_backend" ]; then
                        g_binmode=1
                      else
                        rm -f /tmp/gate_probe_$$
                        echo "  [$g_lang] backend gate: NO RENDERER — sync the worktree (setup_backends.sh --sync) for the shir_render bin, or add a ${g_lang}_backend bin (c's pattern). The gate lands with the renderer."
                        exit 1
                      fi
                      # the sh2.*/TODO stub gate applies to every backend
                      # except js (its render is the ESTree JSON contract —
                      # see the js|perl arm)
                      g_stubgate=1
                      g_eq=1
                      rm -f /tmp/gate_probe_$$;;
                  esac
                  corpus=$(ls "$SUB"/examples/*.sh "$WORKSPACE"/sh2perl/frontends/*/testdata/*.sh 2>/dev/null)
                  # ── EQUIVALENCE gate (every backend with a toolchain) ──────
                  # A render-clean file (exit 0; no stubs where the stub gate
                  # applies) must ALSO match bash's stdout when compiled+run
                  # — wrong-but-compiling code no longer passes. perl runs
                  # its render under perl; js runs the emitted ESTree JSON
                  # through estree-runner.mjs (the harness's estree→js + the
                  # real sh2.* runtime); the scaffolds compile+run natively.
                  # STDERR IS IGNORED ON BOTH SIDES: the reference runs
                  # `bash file 2>/dev/null` and the translation runs with its
                  # stderr discarded too — only stdout is ever compared, so a
                  # translation is never forced to reproduce (or suppress)
                  # tool diagnostics, command-not-found messages, or
                  # `echo >&2` behavior. (This was previously asymmetric —
                  # the translation side used `2>&1`, merging its stderr into
                  # the diff, which forced renderers to inject a global
                  # stderr-silencer to pass.)
                  # MULTITASKING: SERIAL by design. The gate is a correctness
                  # signal, not a benchmark — 7 scaffold workers × parallel
                  # gcc/go/rustc compiles would spike the shared 8-core box
                  # (already load 20+). The worker's --wait load gate throttles
                  # the gate as a whole; per-file runs are one-at-a-time. Set
                  # EQUIV_PARALLEL=N to enable xargs -P N if gate time ever
                  # becomes the bottleneck.
                  #
                  # YIELD (2026-09-28). The --wait load gate runs BEFORE the
                  # worker takes .gate.lock, so it is stale the moment the
                  # 1-2h corpus pass begins — and a pass holds the lock the
                  # whole time, so nothing else can even try to measure the
                  # box. Measured: load1 115 on 16 cores with a single c gate
                  # running (its per-file `clang --analyze` keeps ~10 procs
                  # resident) while fail-estree sat at 0% CPU for 15 min
                  # without finishing. The gate meant to PROTECT the box was
                  # the thing saturating it.
                  #
                  # So the pass cooperatively yields: every YIELD_EVERY files
                  # it pauses and waits for load to fall back under the same
                  # threshold --wait uses. It keeps the lock (releasing it
                  # would let another worker start a competing pass), and the
                  # wait is bounded and fail-open, so a busy box costs this
                  # gate time but never correctness and never a deadlock.
                  # GATE_YIELD_EVERY=0 disables; GATE_YIELD_MAX_WAIT bounds
                  # each pause (default 30s, reduced from 120s).
                  #
                  # SCOPE (2026-10-01). The dstate half of the trigger was
                  # box-wide, so this pause fired on OTHER processes' work and
                  # then held the fleet's only gate lock while waiting for a
                  # condition the other blocked workers could not help clear.
                  # wait_for_load now counts D-state over THIS gate's subtree,
                  # so a pause means our own compiles are blocked. The two
                  # changes are one fix: a yield that cannot help anyone should
                  # not hold a lock, and a yield that can help should not wait
                  # long. Measured on the rust log: 924 of 925 pauses were
                  # triggered by foreign D-state (runq>24 fired once).
                  # Set GATE_DSTATE_SCOPE=box to restore the old blunt
                  # behaviour.
                  eq_tool=""; eq_ext=""
                  case "$g_lang" in
                    c)      eq_tool="cc";        eq_ext="c";;
                    go)     eq_tool="/snap/go/current/bin/go"; eq_ext="go";;
                    python) eq_tool="python3";    eq_ext="py";;
                    rust)   eq_tool="rustc";      eq_ext="rs";;
                    zig)    eq_tool="zig";        eq_ext="zig";;
                    sh)     eq_tool="sh";         eq_ext="sh";;
                    fish)   eq_tool="fish";       eq_ext="fish";;
                    zsh)    eq_tool="zsh";        eq_ext="zsh";;
                    java)   eq_tool="javac";      eq_ext="java";;
                    perl)   eq_tool="perl";       eq_ext="pl";;
                    js)     eq_tool="node";       eq_ext="json";;
                  esac
                  eq_gate=0; eq_pass=0; eq_fail=0
                  if [ "$g_eq" = 1 ] && [ -n "$eq_tool" ] && command -v "$eq_tool" >/dev/null 2>&1; then
                    eq_gate=1
                  fi
                  pass=0; skip=0; fail=0; fails=""; stub_total=0; stub_files=0; al_count=0; sa_fail_total=0; emitfail=0
                  # sh backend blessed-fail allowlist (AGENTS.md guardrail: a
                  # failing test may be allowlisted ONLY for a KNOWN RUNTIME
                  # LIMITATION, never to hide a transpiler bug). Entries are
                  # per-file with a documented reason + unblock condition —
                  # see $BT/sh/gate-allowlist.txt. A file whose precondition
                  # no longer holds is counted as a REAL fail, never masked.
                  sh_allowlist="$BT/sh/gate-allowlist.txt"
                  sh_allowlisted() { # $1 = basename -> 0 (no) / 1 (yes, skip)
                    [ "$g_lang" = sh ] && [ -f "$sh_allowlist" ] || return 1
                    command grep -q "^$1|" "$sh_allowlist" || return 1
                    # conditional entries: the allowlist applies only while
                    # the documented environment squatter is present
                    case "$1" in
                      cat-dash-stdin.sh)
                        [ -e /tmp/out.txt ] && [ ! -w /tmp/out.txt ] || return 1;;
                    esac
                    return 0
                  }
                  GATE_YIELD_EVERY="${GATE_YIELD_EVERY:-25}"
                  # 120s -> 30s. This pause happens INSIDE `flock -o .gate.lock`,
                  # so every second of it is a second the other four backend
                  # workers cannot run at all. With the dstate signal now
                  # gate-local (wait_for_load), a pause means THIS gate's own
                  # compiles are blocked — which is worth a short breather, but
                  # not half a minute per occurrence across 26 occurrences per
                  # pass (26 x 120s = 52 min of a pass spent asleep, holding
                  # the fleet's only gate lock). 30s keeps the cooperative
                  # intent and bounds the fleet-wide cost of one pass to 13
                  # min worst case.
                  GATE_YIELD_MAX_WAIT="${GATE_YIELD_MAX_WAIT:-30}"
                  gate_seen=0
                  for f in $corpus; do
                    # Cooperative yield (see the YIELD note above): let the box
                    # breathe every GATE_YIELD_EVERY files. The load gate the
                    # worker ran before taking the lock is stale by now, and
                    # this pass is the thing that pushed load over the line.
                    # Bounded and fail-open — it can cost wall-clock, never a
                    # verdict, and never a stall if the box stays busy.
                    if [ "$GATE_YIELD_EVERY" -gt 0 ]; then
                      gate_seen=$((gate_seen+1))
                      if [ $((gate_seen % GATE_YIELD_EVERY)) -eq 0 ]; then
                        wait_for_load 1.5 5 "$GATE_YIELD_MAX_WAIT" || true
                      fi
                    fi
                    # shIR emit from the CORE (the A1 contract source of truth):
                    # if the core emits nothing (rc!=0 or empty JSON — the 4
                    # parse-error examples), SKIP (not a backend gap). The emit
                    # must be failure-tolerant: the core A1 emitter is rebuilt by
                    # estree worker CONSTANTLY, so a mid-relink window (or a WIP
                    # binary that crashes on one input) makes --shir exit
                    # nonzero — and under set -euo pipefail the unguarded
                    # assignment used to kill the WHOLE gate silently (no
                    # verdict line, rc!=0, zero evidence — the 2026-08-16T11:20
                    # sh run, the only silent death in gate history). A loud
                    # skip keeps the gate alive and leaves the file + rc in the
                    # log; an anomalous skip count is the visible signal (core-
                    # emit health is the estree gate's job, not this gate's).
                    # THE EXEC-FAILURE CLASS IS RETRIED AT THE CALL SITE
                    # (harness/emit-shir-retry.sh): the shared target dir is
                    # relinked WHILE this loop runs, and 2026-10-25 measured
                    # the path ABSENT (rc=127, `stat` -> GONE) on two files of
                    # an otherwise 648/650-green run — which collapsed the whole
                    # verdict to `CRASHED (no classification)`, discarding a
                    # corpus for a two-file window. The retry is narrow: a
                    # PRESENT emitter that rejects an input keeps its rc on the
                    # FIRST attempt and is still counted a FAIL below.
                    shir=$("$ROOT/harness/emit-shir-retry.sh" "$g_otrans" "$f") || {
                      rc=$?
                      # AN EMIT FAILURE IS NOT A SKIP. It was counted as one
                      # until 2026-09-30, and that is actively harmful: a skip
                      # is excluded from the fail count, so a run in which the
                      # emitter could not be executed at all reported FEWER
                      # failures and the board read it as progress. Measured:
                      # the perl gate's 20:55 run reported 397 fail where the
                      # true figure is 401, purely because 7 files came back
                      # rc=127 (exec failure) and were skipped; the next run,
                      # with the emitter available, was back to 401. A
                      # measurement that could not be taken must not lower the
                      # measured failure count.
                      #
                      # NOTE ON THE OLD COMMENT ("core emitter
                      # transient/mid-rebuild"): that explanation was an
                      # inherited guess and it does not hold. Verified 2026-09-30
                      # — cargo replaces a built binary by RENAME, so the path
                      # is never un-runnable: 500 rebuilds with a concurrent
                      # exec loop gave `present=500 absent=0`, and 600 execs
                      # across ~30 rebuilds gave `exec_failures=0`. There is
                      # also no `cargo clean` anywhere that removes this
                      # binary. rc=127 is exec failure (timeout gives 124; the
                      # emitter's own errors give 1), but the trigger was not
                      # reproducible — 647/647 files emit rc=0 on demand. So the
                      # line now reports what is KNOWN (the rc, and the identity
                      # of the binary that was invoked) instead of asserting a
                      # cause, which is what makes the next occurrence
                      # diagnosable.
                      #
                      # CORRECTION 2026-10-25: the "never un-runnable" finding
                      # above was a 500-rebuild sample that missed the window.
                      # Two corpus files emitted rc=127 with `inode=GONE` in one
                      # run (quoted in harness/emit-shir-retry.sh), so the path
                      # CAN be absent. That class is now retried at the call
                      # site instead of being counted, so emitfail below only
                      # counts a failure that survived every attempt.
                      emitfail=$((emitfail+1)); fail=$((fail+1))
                      fails="$f $fails"
                      echo "  [$g_lang] backend gate: shir emit FAILED for $f (rc=$rc, binary=$g_otrans inode=$(stat -c %i "$g_otrans" 2>/dev/null || echo GONE)) — counted as FAIL (an unmeasured file is not a passing file)"
                      continue
                    }
                    if [ -z "$shir" ]; then
                      # rc=0 but NO OUTPUT. Same class as an exec failure: the
                      # file was not measured, and counting it as a skip
                      # excludes it from the fail count and so flatters the
                      # run. The corpus's own comment elsewhere notes the
                      # parse-error class is handled BELOW by `bash -n`, so an
                      # empty emit here is the core declining to produce a
                      # program — a measurement gap, not a deliberate skip.
                      emitfail=$((emitfail+1)); fail=$((fail+1))
                      fails="$f $fails"
                      echo "  [$g_lang] backend gate: shir emit EMPTY for $f (rc=0, no A1) — counted as FAIL (an unmeasured file is not a passing file)"
                      continue
                    fi
                    # a source bash itself cannot parse (the parse-* syntax-
                    # error examples) is NOT a testable translation target:
                    # bash exits 2 before running anything, and the core's
                    # canonical empty-program fallback for a parse failure is
                    # indistinguishable from a genuinely empty file. Skip —
                    # the chimera gate already excludes this class
                    # (original-rc!=0), and the rc-equality verdict would
                    # otherwise fail the empty translation (rc 0) against
                    # bash's rc 2 forever.
                    if ! bash -n "$f" 2>/dev/null; then
                      skip=$((skip+1)); continue
                    fi
                    g_out=""
                    g_rc=0
                    if [ "$g_binmode" = 1 ]; then
                      g_rbin="$g_wt/target/debug/${g_lang}_backend"
                      if g_out=$("$g_rbin" "$f" 2>/dev/null); then ok=1; else g_rc=$?; ok=0; g_out=""; fi
                    else
                      g_rbin="$g_bin"
                      # THE RENDER EXEC IS RETRIED TOO (--mode=render): the
                      # emitter retry above fixed only the FIRST of the gate's
                      # two execs. The renderer lives in the same relinked
                      # target dir, so the same exec window (127 absent, 126
                      # ETXTBSY) hits it one step later and with NO per-file
                      # message — `fail` increments, every classification
                      # counter stays 0, and a 644/651-green corpus collapses
                      # to `CRASHED (no classification)`. Measured 2026-10-26
                      # (go gate): 644/651 green on the runs either side, then
                      # 1 and 2 files failing with no classification. A
                      # renderer that RAN and rejected the A1 keeps its rc on
                      # the first attempt (a real verdict), exactly like emit.
                      if g_out=$(printf '%s' "$shir" | "$ROOT/harness/emit-shir-retry.sh" --mode=render "$g_bin" "$g_flag" 2>/dev/null); then ok=1; else g_rc=$?; ok=0; g_out=""; fi
                    fi
                    if [ "$ok" = 0 ]; then
                      # Name the file even when nothing can classify it: the
                      # unclassified path used to be the ONE failure that
                      # printed nothing, so a CRASHED verdict could not say
                      # which file (or which rc) caused it.
                      echo "  [$g_lang] backend gate: RENDER FAILED for $f (rc=$g_rc, renderer=$g_rbin flag=${g_flag:-<none>} inode=$(stat -c %i "$g_rbin" 2>/dev/null || echo GONE)) — counted as FAIL (unclassified: no stub/equiv/static-analysis verdict)"
                    fi
                    # STUB GATE: an emitted sh2.* stub call
                    # (sh2_exec()/sh2GetVar()/...) or TODO(unsupported) marker
                    # is UNFINISHED lowering — the file FAILS until the stubs
                    # are replaced with native code, so the failure-driven
                    # worker grinds them to zero instead of sleeping on a
                    # green-but-stubby renderer. Off for js: its output is
                    # the ESTree JSON contract, where sh2.* is the real
                    # runtime namespace (enforced by the estree gate's
                    # whitelist, not by this grep).
                    if [ "$g_stubgate" = 1 ]; then
                      # STUB vs DIAGNOSTIC: the pattern must require a CALL —
                      # `sh2[A-Za-z_0-9]+\(` — not merely the prefix `sh2...`.
                      # The loose `sh2[A-Za-z_]` matched any string starting
                      # sh2+letter, so an emitted diagnostic such as
                      # `fprintf(stderr, "sh2c: out of memory")` counted as a
                      # stub and failed the file for a bogus reason. Real stubs
                      # are calls (sh2_exec(, sh2GetVar(); a message is not a
                      # stub. (harness/*.sh carry copies of the loose pattern;
                      # this is the canonical gate.)
                      s=$(printf '%s' "$g_out" | grep -cE 'TODO\(unsupported\)|sh2[A-Za-z_0-9]+\(' || true)
                    else
                      s=0
                    fi
                    stub_total=$((stub_total + s))
                    if [ "$ok" = 1 ] && [ "$s" -eq 0 ]; then
                      # ANTI-CHEAT (perl only): the equivalence gate alone
                      # would PASS a bash-wrapper / qx-cheat — stdout matches
                      # bash because it IS bash (sh2perl, not sh2sh). Mirror
                      # ./fail's two guards: reject the whole-script
                      # `system('bash', '<file>')` fallback, and run
                      # check_qx.pl on the render (builtins must lower
                      # NATIVELY). A violation = the file FAILS the gate even
                      # though its stdout happens to match.
                      if [ "$g_lang" = perl ]; then
                        if printf '%s' "$g_out" | command grep -qE "system\('bash',\s*'[^']*'\)"; then
                          echo "  [perl] anti-cheat: bash-wrapper fallback in $f — FAIL" >> "$WORKSPACE/loop-backend-perl.log"
                          fail=$((fail+1)); fails="$f $fails"; continue
                        fi
                        printf '%s' "$g_out" > /tmp/eq_$$.pl
                        # capture the count, NOT the pipeline status: check_qx
                        # exits with the violation count (nonzero), so under
                        # set -euo pipefail a `perl ... | grep -q FAIL` if-
                        # condition is ALWAYS false (pipefail propagates
                        # check_qx's nonzero) — grep matched but the branch
                        # never fired. Count + test the count instead.
                        qxout=$(perl "$ROOT/check_qx.pl" /tmp/eq_$$.pl 2>/dev/null | grep -c FAIL || true)
                        if [ "${qxout:-0}" -gt 0 ]; then
                          echo "  [perl] anti-cheat: check_qx violation in $f — FAIL" >> "$WORKSPACE/loop-backend-perl.log"
                          fail=$((fail+1)); fails="$f $fails"; continue
                        fi
                      fi
                      if [ "$eq_gate" = 1 ]; then
                        # EQUIVALENCE: compile+run the render, diff its stdout
                        # against `bash "$f"` and compare exit codes (perl/sh:
                        # equality — a faithful translation reproduces bash's
                        # final status, which is legitimately nonzero for many
                        # scripts; rust joined this group when its renderer
                        # became rc-faithful; other backends: rc 0 on both
                        # sides, the old contract). A mismatch = wrong lowering
                        # the worker must fix (the gate's correctness oracle).
                        # java: javac requires the public class in a file named
                        # Sh2Program.java — write there (serial gate, no clash).
                        # the render-write must be failure-tolerant too (same
                        # set -e silent-death class): a full disk (the 10:29
                        # t32_redirect host had the root fs at 98%) makes the
                        # unguarded printf kill the gate with no verdict line.
                        if [ "$g_lang" = java ]; then
                          printf '%s' "$g_out" > /tmp/Sh2Program.java || { echo "  [$g_lang] backend gate: cannot write the java render for $f (disk?) — counted as fail"; fail=$((fail+1)); fails="$f $fails"; continue; }
                        else
                          printf '%s' "$g_out" > /tmp/eq_$$.$eq_ext || { echo "  [$g_lang] backend gate: cannot write the $eq_ext render for $f (disk?) — counted as fail"; fail=$((fail+1)); fails="$f $fails"; continue; }
                        fi
                        eq_exit=1
                        # STATIC-ANALYSIS GATE (c): the generated C must be
                        # clean under clang's static analyzer — a warning is
                        # unfinished/unsafe lowering, not just a runtime
                        # mismatch. This is a REQUIREMENT on top of the
                        # compile+run equivalence: code that compiles and even
                        # matches bash's stdout but trips the analyzer (e.g.
                        # the null-param / null-deref findings in the emitted
                        # runtime helpers) FAILS the gate — the renderer must
                        # address it, not ship it. Skipped when clang is
                        # absent (the compile arm still needs cc).
                        sa_fail=0
                        if [ "$g_lang" = c ] && command -v clang >/dev/null 2>&1; then
                          # clang --analyze exits 0 even when it EMITS warnings
                          # (nonzero only on errors), so the gate must grep the
                          # analyzer output for a warning/error line, not trust
                          # the exit code.
                          if clang --analyze /tmp/eq_$$.c 2>&1 | command grep -qE "warning:|error:"; then
                            sa_fail=1
                          fi
                        fi
                        # HERMETIC equivalence CWD (perl): the workspace root
                        # is churned by concurrent workers (logs, scratch
                        # .txt/.log/.dat appearing mid-gate), so corpus files
                        # that glob or ls the CWD (064_hard_to_generate.sh's
                        # `for file in *.{txt,log,dat}`) flake between the two
                        # sides. Run BOTH sides from an empty per-file scratch
                        # dir — the comparison stays bash-vs-translation in an
                        # identical, stable file set (the corpus is hermetic:
                        # scripts that read relative files create them first
                        # or fail identically on both sides). The scratch
                        # lives in the WORKSPACE, not /tmp: /tmp is churn
                        # central (mktemp storms — 11k entries), and `cd ..` /
                        # `ls -la` scripts (046_cd..sh, 062_hard_to_lex.sh)
                        # would read /tmp's churning `..` link count and
                        # entries; the workspace root is quiet. c adopted it too
                        # (2026-09-29): its arm below runs the compiled binary
                        # from the same scratch the bash reference runs in, so
                        # a cell that globs the CWD sees an identical file set
                        # on both sides. Measured why that matters: with both
                        # sides in the workspace root, a single .log landing
                        # there between the two runs — a concurrent worker's
                        # log, i.e. the normal state of this box — gave bash's
                        # `for file in *.{txt,log,dat}` an extra match the
                        # already-finished C run never saw, and 064_hard_to
                        # _generate.sh reported a stdout mismatch on 15/15
                        # trials. WORKTREES are not ENOUGH (measured
                        # 2026-09-30, rust): the worker does `cd "$rw_dir"`,
                        # so a gate globs the worktree root — 12 files, not
                        # the workspace root's 66. Five of those 12 are
                        # written BY THE PASS ITSELF (config.txt,
                        # comparison.txt, errors.log, users.txt,
                        # final_result.txt — 064 creates config.txt before
                        # line 121 globs it), so the CWD is a postcondition
                        # of the run's own side effects, plus untracked AI
                        # debris (x.py, a file named `-`). A worktree
                        # isolates PROVENANCE (src/, target/, git index),
                        # not PROCESS STATE. Every backend that executes the
                        # corpus needs the scratch; the ones left are the
                        # unscoped scaffolds (go/python/zig/sh/fish/java),
                        # which have not yet been exercised through 064.
                        eq_scratch=""
                        if [ "$g_lang" = "perl" ] || [ "$g_lang" = "c" ] || [ "$g_lang" = "rust" ]; then
                          eq_scratch=$(mktemp -d "$WORKSPACE/.eq_scratch_$$.XXXXXX")
                        fi
                        # SESSION TEARDOWN for every example-executing
                        # invocation below. `timeout` signals only its direct
                        # child, and `setsid` alone is NOT enough (commit
                        # 91c9defe): a corpus example can spawn a producer
                        # that outlives the group — 096_head_procsub.sh is
                        # `head <(while true; do echo .; sleep 1; done)`, and
                        # with SIGPIPE ignored (systemd IgnoreSIGPIPE=yes, and
                        # every worker inherits it) the writer survives the
                        # pipe close, gets reparented to init, and spins
                        # forever in a group whose leader is already dead —
                        # nothing left for `timeout -k` to signal. Those
                        # survivors accumulated until the c/perl gates hit
                        # pids.max and reported ~551/555 "Can't fork".
                        # kill-session.sh runs the command in its own session
                        # and, after the command is reaped, kills every
                        # remaining member of THAT session (reparenting
                        # changes the parent, not the session). It leaves
                        # other sessions alone and passes the exit status
                        # through, so 124-on-timeout is still detected below.
                        KS="$ROOT/harness/kill-session.sh"
                        case "$g_lang" in
                          c)    # argv0 = the source path (what `bash "$f"` sees), so
                                # $0-dependent stdout agrees with bash — the same
                                # treatment rust/zsh/perl already get. Running the
                                # raw binary made `$0` the /tmp path, which
                                # FALSE-FAILED scripts that print $0 in usage text
                                # (057_case.sh: "Usage: .../057_case.sh {start|stop}"
                                # vs "Usage: /tmp/eq_$$_bin ...").
                                cc /tmp/eq_$$.c -o /tmp/eq_$$_bin 2>/dev/null && { if [ -n "$eq_scratch" ]; then (cd "$eq_scratch" && "$KS" timeout -k 2 15 bash -c 'exec -a "$0" "$1"' "$f" /tmp/eq_$$_bin > /tmp/eq_$$_out 2>/dev/null); else "$KS" timeout -k 2 15 bash -c 'exec -a "$0" "$1"' "$f" /tmp/eq_$$_bin > /tmp/eq_$$_out 2>/dev/null; fi; } && eq_exit=0 || eq_exit=$?;;
                          go)   "$KS" timeout 30 "$eq_tool" run /tmp/eq_$$.go > /tmp/eq_$$_out 2>/dev/null && eq_exit=0;;
                          python) # argv0 = the source path (what `bash "$f"` sees):
                                # the render reads $0 from $SH2_ARGV0 (the exact
                                # string bash sees, fish-arm precedent), falling
                                # back to its own path standalone. Without this,
                                # $0-dependent stdout FALSE-FAILs (057_case.sh:
                                # "Usage: .../057_case.sh ..." vs "/tmp/eq_$$...").
                                SH2_ARGV0="$f" "$KS" timeout 15 python3 /tmp/eq_$$.py > /tmp/eq_$$_out 2>/dev/null && eq_exit=0;;
                          rust) # argv0 = the source path (what `bash "$f"` sees),
                                # mirroring the sh/perl arms — the rust renderer
                                # reads $0 via std::env::args (self-location,
                                # dirname-of-$0, usage lines), so running the
                                # raw binary path would mismatch bash on those.
                                # The REAL exit code is captured (not collapsed
                                # to 0/1): the rust renderer's main() exits with
                                # the last statement's rc, so the verdict
                                # compares it to bash's — scripts that exit
                                # nonzero BY DESIGN (exit 1/3, short-circuits)
                                # pass when the translation reproduces the code
                                # (the old rc=0-on-both-sides rule made them
                                # unpassable; the sh/perl arms adopted equality
                                # first). A 124 (timeout) is caught below.
                                rustc /tmp/eq_$$.rs -o /tmp/eq_$$_bin 2>/dev/null && { if [ -n "$eq_scratch" ]; then (cd "$eq_scratch" && "$KS" timeout -k 2 15 bash -c 'exec -a "$0" "$1"' "$f" /tmp/eq_$$_bin > /tmp/eq_$$_out 2>/dev/null); else "$KS" timeout -k 2 15 bash -c 'exec -a "$0" "$1"' "$f" /tmp/eq_$$_bin > /tmp/eq_$$_out 2>/dev/null; fi; } && eq_exit=0 || eq_exit=$?;;
                          zig)  # the REAL exit code is captured (not collapsed to
                                # 0/1): `zig run` propagates the program's status
                                # (main() reaches `std.process.exit(N)` for a
                                # lowered `exit N`), so the equality verdict below
                                # compares it to bash's — scripts that exit nonzero
                                # BY DESIGN (t83_exit.sh exits 3) were unpassable
                                # under the old rc=0-on-both-sides rule. Verified
                                # rc-faithful on 92/92 stub-free, bash-parseable
                                # corpus files (stdout AND exit code both match),
                                # the same evidence that admitted rust/zsh/c.
                                #
                                # UU-FFI (UU-FFI.md): link libcoreutils_ffi.so
                                # when it is built so the renderer's in-process
                                # arm is exercised, otherwise render the
                                # fork/exec fallback (exactly the C gate's rule).
                                # `-lc` is REQUIRED: a Rust cdylib does not
                                # initialise without libc and uu_run segfaults
                                # (measured — the identical zig printed
                                # correctly with -lc and crashed without it).
                                uu_lib="$SUB/runtime/lib/libcoreutils_ffi.so"
                                if [ -f "$uu_lib" ]; then
                                  export SH2_UU_FFI=1
                                  # zig spells rpath as a first-class flag;
                                  # `-Wl,-rpath,...` is rejected with
                                  # "unrecognized parameter" (which failed
                                  # every single file before this was fixed).
                                  uu_zig_flags="-lc -L$SUB/runtime/lib -lcoreutils_ffi -rpath $SUB/runtime/lib"
                                else
                                  export SH2_UU_FFI=0
                                  uu_zig_flags=""
                                fi
                                # shellcheck disable=SC2086
                                "$KS" timeout 30 "$eq_tool" run /tmp/eq_$$.zig $uu_zig_flags > /tmp/eq_$$_out 2>/dev/null && eq_exit=0 || eq_exit=$?;;
                          zsh)  # argv0 = the source path (what `bash "$f"` sees),
                               # mirroring the perl/sh arms. The REAL exit
                               # code is captured (not collapsed to 0/1): the
                               # verdict compares it to bash's exit code
                               # (zsh joined the equality group like sh/rust).
                                "$KS" timeout -k 2 15 zsh -c 'eval "$(< /dev/fd/3)"' "$f" 3< /tmp/eq_$$.zsh > /tmp/eq_$$_out 2>/dev/null && eq_exit=0 || eq_exit=$?;;
                          sh)   # argv0 = the source path (what `bash "$f"` sees),
                               # mirroring the perl arm below. The REAL exit
                                # code is captured (not collapsed to 0/1): the
                                # verdict compares it to bash's, so scripts
                                # that exit nonzero BY DESIGN (exit 1/3,
                                # short-circuits) pass when the translation
                                # reproduces the code — the old rc=0-on-both-
                                # sides rule made them unpassable (the perl
                                # arm adopted this first; the sh renders are
                                # stdout- AND rc-identical to bash on the
                                # whole corpus — verified per-file). A 124
                                # (timeout) is caught by the guard below.
                                # PROCESS GROUP, not just the shell. Several
                                # corpus examples spawn an INFINITE producer via
                                # process substitution — 096_head_procsub.sh is
                                # literally `head <(while true; do echo .; sleep 1; done)`.
                                # `timeout` signals only its direct child, so the
                                # `sh` died and the substitution SURVIVED, reparented
                                # to init, spinning forever. Those survivors
                                # accumulated (205 at last count) and one held
                                # .gate.lock for 3h+, which blocked the c and perl
                                # backend gates indefinitely — the log simply went
                                # quiet, with no error anywhere.
                                # `setsid` puts the whole subtree in its own group
                                # so the timeout's kill reaches the producer too —
                                # but a group is NOT enough (see 91c9defe): a
                                # producer that outlives its shell is reparented
                                # into a group whose leader is already dead, and
                                # `timeout -k` has nothing left to signal. The
                                # wrapper additionally sweeps the SESSION.
                                # Keep the 15s bound; only the blast radius changes.
                                "$KS" timeout -k 2 15 sh -c '. /dev/fd/3' "$f" 3< /tmp/eq_$$.sh > /tmp/eq_$$_out 2>/dev/null && eq_exit=0 || eq_exit=$?;;
                           fish) # fish runs scripts directly and has no `$0`;
                                # the render learns the script's own path from
                                # `status filename`, which only matches bash when
                                # fish is handed the SAME path string bash was —
                                # and this arm runs the render from a scratch
                                # file. Exporting SH2_ARGV0="$f" (the exact
                                # string `bash "$f"` sees) makes `$0`,
                                # `dirname "$0"` and usage lines agree on both
                                # sides; the render falls back to
                                # `status filename` when it is unset, so a
                                # standalone run stays correct. Loose exit-code
                                # contract (eq_exit=0 && bash_rc=0).
                                SH2_ARGV0="$f" "$KS" timeout -k 2 15 fish /tmp/eq_$$.fish > /tmp/eq_$$_out 2>/dev/null && eq_exit=0 || eq_exit=$?;;
                           java) javac -d /tmp /tmp/Sh2Program.java 2>/dev/null && "$KS" timeout 15 java -cp /tmp Sh2Program > /tmp/eq_$$_out 2>/dev/null && eq_exit=0;;
                          perl) # argv0 = the source path (what `bash "$f"` sees) so
                                # $0-dependent stdout agrees with bash — the exact
                                # mirror of fail-estree's perl runner. The REAL exit
                                # code is captured (not collapsed to 0/1): the check
                                # below compares it to bash's, so scripts that exit
                                # nonzero BY DESIGN (exit 1/3, short-circuits, bad
                                # substitutions) pass when the translation
                                # reproduces the code — the old rc=0-on-both-sides
                                # rule made them unpassable for every backend.
                                (cd "$eq_scratch" && "$KS" timeout 15 perl -M5.010 -e '$0 = shift @ARGV; my $__f = shift @ARGV; do $__f' "$f" /tmp/eq_$$.pl) > /tmp/eq_$$_out 2>/dev/null && eq_exit=0 || eq_exit=$?;;
                          js)   "$KS" timeout 20 node "$WORKSPACE/harness/estree-runner.mjs" /tmp/eq_$$.json --source "$f" > /tmp/eq_$$_out 2>/dev/null && eq_exit=0;;
                        esac
                        bash_rc=0
                        if [ -n "$eq_scratch" ]; then
                          (cd "$eq_scratch" && "$KS" timeout 15 bash "$f") > /tmp/eq_$$_ref 2>/dev/null || bash_rc=$?
                        else
                          "$KS" timeout -k 2 15 bash "$f" > /tmp/eq_$$_ref 2>/dev/null || bash_rc=$?
                        fi
                        # stdout diff + exit-code verdict. perl/sh/rust: the codes
                        # must MATCH (bash's final status is the last command's —
                        # scripts legitimately exit nonzero; a faithful
                        # translation reproduces the code). rust's renderer is
                        # rc-faithful (main() exits the last statement's rc) and
                        # its arm captures the TRUE code + self-locates like
                        # bash, so it joined the equality group. other backends:
                        # the old contract (translation rc 0 AND reference rc 0)
                        # stays — their arms collapse rc to 0/1, so equality
                        # would false-pass a compile/run failure against a
                        # nonzero-exit reference. A 124 (timeout) on EITHER side
                        # is a fail, never a pass (both sides empty would
                        # otherwise "match").
                        # c joined the equality group when its arm gained
                        # argv0 matching (43a80c87): the renderer was ALREADY
                        # rc-faithful — verified 55/55 files reproduce bash's
                        # exit code — but the old rc=0-on-both-sides rule made
                        # scripts that exit nonzero BY DESIGN unpassable
                        # (057_case.sh exits 1 for its usage error, and the
                        # renderer reproduces that exactly).
                        # zig joined the equality group when its arm began
                        # capturing the TRUE rc (same session): the renderer was
                        # ALREADY rc-faithful — verified 92/92 stub-free,
                        # bash-parseable corpus files reproduce bash's stdout AND
                        # exit code — but the old rc=0-on-both-sides rule made
                        # scripts that exit nonzero BY DESIGN unpassable
                        # (t83_exit.sh exits 3; the render emits
                        # `std.process.exit(@intCast(3))` and `zig run` returns
                        # it). That single file was the gate's only equivalence
                        # fail.
                        # python joined the equality group when its renderer
                        # became rc-faithful: every statement records its rc
                        # in __sh_rc (externals/captures/pipelines record the
                        # real code, native statements reset to 0, compound
                        # statements own it via their last command) and the
                        # program ends with `sys.exit(__sh_rc)` — verified
                        # rc-equal on the nonzero-by-design corpus (057_case
                        # exits 1, the echo-backtick usage errors exit 1,
                        # parse-bracket-subshell-pipe's failed && chain
                        # exits 1).
                        if [ "$sa_fail" = 0 ] && [ "$eq_exit" != 124 ] && [ "$bash_rc" != 124 ] \
                           && { { { [ "$g_lang" = "perl" ] || [ "$g_lang" = "sh" ] || [ "$g_lang" = "rust" ] || [ "$g_lang" = "zsh" ] || [ "$g_lang" = "c" ] || [ "$g_lang" = "zig" ] || [ "$g_lang" = "python" ]; } && [ "$eq_exit" = "$bash_rc" ]; } \
                                || { { [ "$g_lang" != "perl" ] && [ "$g_lang" != "sh" ] && [ "$g_lang" != "rust" ] && [ "$g_lang" != "zsh" ] && [ "$g_lang" != "c" ] && [ "$g_lang" != "zig" ] && [ "$g_lang" != "python" ]; } && [ "$eq_exit" = 0 ] && [ "$bash_rc" = 0 ]; }; } \
                           && diff -q /tmp/eq_$$_out /tmp/eq_$$_ref >/dev/null 2>&1; then
                          pass=$((pass+1)); eq_pass=$((eq_pass+1))
                        else
                          if [ "$sa_fail" = 1 ]; then
                            sa_fail_total=$((sa_fail_total+1))
                          fi
                          if sh_allowlisted "$(basename "$f")"; then
                            skip=$((skip+1)); al_count=$((al_count+1))
                          else
                            fail=$((fail+1)); eq_fail=$((eq_fail+1)); fails="$f $fails"
                          fi
                        fi
                        # the cleanup must never kill the gate under set -e: a
                        # root-owned leftover in /tmp (operator artifacts like
                        # /tmp/Sh2Program.java) makes rm exit 1.
                        rm -f /tmp/eq_$$_bin /tmp/eq_$$_out /tmp/eq_$$_ref /tmp/eq_$$.$eq_ext /tmp/Sh2Program.class /tmp/Sh2Program.java || true
                        [ -n "$eq_scratch" ] && rm -rf "$eq_scratch"
                      else
                        pass=$((pass+1))
                      fi
                    else
                      fail=$((fail+1))
                      [ "$s" -gt 0 ] && stub_files=$((stub_files+1))
                      fails="$f $fails"
                    fi
                  done
                  # A CRASHED gate must never be able to report a plausible
                  # test score. `N fail` with EVERY classification counter at
                  # zero means the per-file fail branch ran without
                  # classifying anything: every real failure increments one of
                  # {stubs, equiv, static-analysis}, so an all-zero trio is a
                  # failure OF MEASUREMENT (the render command returned
                  # non-zero, leaving g_out empty) — deterministically
                  # detectable, and exactly the shape that printed
                  # "0/647 render OK, 637 fail (0 stubs, 0 equiv, 0
                  # static-analysis)" on 2026-09-08 and was read as 637 real
                  # regressions for 15 days. Refuse the verdict instead.
                  if [ "$fail" -gt 0 ] && [ "$stub_files" -eq 0 ] && [ "$eq_fail" -eq 0 ] && [ "$sa_fail_total" -eq 0 ]; then
                    echo "  [$g_lang] backend gate: CRASHED (no classification) — $fail/$((pass+skip+fail)) files failed and NONE produced a stub/equiv/static-analysis verdict; not a test score — failing: $fails" >&2
                    exit 1
                  fi
                  echo "  [$g_lang] backend gate: $pass/$((pass+skip+fail)) corpus render OK, $fail fail ($stub_files stubs, $eq_fail equiv, $sa_fail_total static-analysis), $skip skip ($al_count allowlisted) — $stub_total stubs emitted${emitfail:+; $emitfail of them emit-failed (core emitter could not run — a MEASUREMENT failure, not a skip)}${eq_gate:+; equiv: $eq_pass pass vs bash}"
                  # the Go corpus through this backend (the dog-food target):
                  # the Go→<lang> verdict is part of the backend's scope. rust
                  # measures it (fail-go --rust); the corpus-wide bash gate
                  # above is the primary ladder, this is the Go-side pin.
                  if [ "$g_lang" = "rust" ] && [ -x "$WORKSPACE/fail-go" ]; then
                    if bash "$WORKSPACE/fail-go" --rust --gate >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                      echo "  [rust] Go corpus via fail-go --rust: GREEN" >> "$WORKSPACE/loop-backend-$g_lang.log"
                    else
                      echo "  [rust] Go corpus via fail-go --rust: RED — Go→Rust ladder (a backend gap; the worker grinds it)" >> "$WORKSPACE/loop-backend-$g_lang.log"
                      fail=$((fail+1))
                    fi
                  fi
                  # the KNOWN report location (summarize-progress.sh reads this,
                  # not the log): one timestamped line, newest last.
                  #
                  # The emit-failure count goes here too, and it was MISSING
                  # from this line when the skip->fail change landed: the
                  # console echo above showed it, so a run that could not
                  # measure files looked clean in the log while the report
                  # row said only "N fail" with no way to tell an
                  # unmeasured file from a measured-and-failed one. Appended
                  # as a trailing clause so the existing
                  # "<n> skip" field keeps its position and any consumer
                  # parsing the row still reads the same first fields.
                  mkdir -p "$WORKSPACE/gate-reports"
                  printf '%s [%s] backend gate: %s/%s corpus render OK, %s fail (%s stubs, %s equiv, %s static-analysis), %s skip%s\n' \
                    "$(date +%FT%T)" "$g_lang" "$pass" "$((pass+skip+fail))" "$fail" "$stub_files" "$eq_fail" "$sa_fail_total" "$skip" \
                    "$([ "$emitfail" -gt 0 ] && printf '; %s EMIT-FAILED (core emitter could not run — a MEASUREMENT failure, not a skip)' "$emitfail")" \
                    >> "$WORKSPACE/gate-reports/backend-$g_lang.report"
                  # CHIMERA gate (sh only): the bash-free WSL sandbox (BSD
                  # shell + busybox toolchain, no bash/perl/GNU coreutils). A
                  # test PASSES only if it passes under BOTH Ubuntu (dash,
                  # above) AND Chimera — so chimera failures union into the
                  # worker's work list. Skipped gracefully where the sh-gate
                  # deployment (the sudo rule + harness script) is absent.
                  if [ "$g_lang" = "sh" ] && command -v sh-gate >/dev/null 2>&1 && [ -x "$WORKSPACE/harness/chimera-gate.sh" ]; then
                    if bash "$WORKSPACE/harness/chimera-gate.sh" "$g_wt/target/debug/shir_render" "$WORKSPACE"; then
                      echo "  [sh] backend gate: chimera green (passes under Ubuntu AND Chimera)"
                    else
                      chimera_rc=$?
                      if [ "$chimera_rc" -eq 2 ]; then
                        # deployment missing/broken (no sh-gate binary, or the
                        # WSL sandbox failed to start — the chimera-gate's
                        # exit-2 contract) — a sandbox verdict is impossible,
                        # so it is NOT a renderer fail: skip, like the
                        # missing-sh-gate case.
                        echo "  [sh] backend gate: chimera skipped — sandbox deployment unavailable (exit 2)"
                      else
                        fail=$((fail+1))
                        echo "  [sh] backend gate: CHIMERA RED — a test fails if it fails under Ubuntu OR Chimera (lists above)"
                      fi
                    fi
                  fi
                  if [ "$fail" -gt 0 ]; then echo "  fails:"; echo "$fails" | tr ' ' '\n' | grep -v '^$'; echo; exit 1; fi
                  # valgrind memory gate (the C worker): the generated C
                  # must run without memory errors — a bounded sample (the
                  # full 531 under valgrind is too slow for the gate loop)
                  if [ "$g_lang" = "c" ] && command -v valgrind >/dev/null 2>&1; then
                  # the sample listing pipes ls into head: head exits after 25
                  # lines and closes the pipe while ls still has ~500 names to
                  # write, so ls dies on SIGPIPE (141). Under `set -o pipefail`
                  # that 141 becomes the status of the WHOLE pipeline, the
                  # assignment `sample=$(...)` returns nonzero, and `set -e`
                  # kills the gate right here — AFTER it printed its verdict
                  # and wrote the gate report, but BEFORE the valgrind arm can
                  # echo anything. That is why the log showed
                  # "640/647 corpus render OK, 0 fail" immediately followed by
                  # "gate FAILED" with no valgrind line at all: the c gate had
                  # been green and self-killed on a signalling artifact, and no
                  # renderer change could ever fix it. Reproduced 5/5 at rc=141
                  # (and rc=0 with pipefail off). `|| true` takes the assignment's
                  # status from the pipeline's; the 25 lines head DID produce are
                  # intact, so the sample is unchanged — only the bogus 141 is
                  # discarded. (Same class as the corpus loop's guarded shir
                  # emit above: a non-hermetic command must never decide a
                  # verdict under set -e.)
                    sample=$(ls "$SUB"/examples/*.sh 2>/dev/null | head -25 || true)
                    if bash "$WORKSPACE/harness/c_valgrind.sh" $sample >> "$WORKSPACE/loop-backend-$g_lang.log" 2>&1; then
                      echo "  [$g_lang] backend gate: valgrind clean (25-sample)"
                    else
                      echo "  [$g_lang] backend gate: VALGRIND FAILURES — the renderer emits memory errors"; exit 1
                    fi
                  fi
                  exit 0 ;;
  --worker-trapped) # internal: a worker is TRAPPED (repeated build
                  # failures, likely needing a core change it cannot make
                  # in-scope). Ensure a core request exists (fallback to a
                  # trapped marker request), create the sleeping marker
                  # core-requests/sleeping-<name>, and SLEEP until the
                  # estree worker removes the marker (the wake).
                  # Usage: setup_backends.sh --worker-trapped <name> <kind>
                  shift; t_name="$1"; t_kind="$2"
                  t_reqdir="$WORKSPACE/core-requests"
                  mkdir -p "$t_reqdir"
                  # ensure a request exists (fallback if pi didn't write one)
                  if ! ls "$t_reqdir/$t_name-"*.md >/dev/null 2>&1; then
                    req="$t_reqdir/$t_name-$(date +%Y%m%d-%H%M%S).md"
                    {
                      printf '# %s: TRAPPED (build fails repeatedly)\n\n' "$t_name"
                      printf '## NEED\n'
                      printf 'The %s worker cannot build. DIAGNOSE first (its own gate log), then FILE BY TYPE (PLAN §11 / core-requests/README.md): a NEW shIR node -> a contract-gen SPEC (core-requests/contracts/<node>.json); a NEW transform -> an .rs offer with the §11.4 manifest (core-requests/transforms/offered/<name>.rs); a NEW NODE + its lowerings -> a bundle (core-requests/bundles/<name>/); only a genuine shared-analysis bug -> this .md WITH the diagnosis. NEVER a blind escalate.\n' "$t_name"
                      printf '\n## WHY\n'
                      printf 'Repeated build failures; see frontends-or-backends/%s and harness/.\n' "$t_kind"
                      printf '\n## MINIMAL-CORE-CHANGE\n'
                      printf 'To be determined by the estree worker from the failing build.\n'
                      printf '\n## FAILING-CASE\n'
                      printf 'See the worker log: %s/loop-frontend-or-backend-%s.log.\n' "$WORKSPACE" "$t_name"
                    } > "$req"
                  fi
                  touch "$t_reqdir/sleeping-$t_name"
                  echo "[$(date +%FT%T)] $t_name TRAPPED — sleeping until estree wakes (marker core-requests/sleeping-$t_name)" >> "$WORKSPACE/loop-frontend-or-backend-$t_name.log" 2>/dev/null || true
                  # Age the marker: a sleep that can only be ended by ANOTHER
                  # worker implementing a request is an unbounded wait, and
                  # unbounded waits on a queue whose items can be rejected
                  # (which does not wake) are how a worker disappears. perl
                  # slept 6.5h here on 2026-09-29 with 0 wakes in the entire
                  # estree log, and the log line above still said "backing
                  # off 30 min" — the 30 min backoff had already handed off
                  # to this loop, so nothing in the message said the wait was
                  # now open-ended.
                  #
                  # After $t_sleep_max_s the worker gives up waiting and
                  # exits so its supervisor restarts it and it re-gates
                  # from a clean state. Re-gating is the point: a worker
                  # stuck behind a stale marker contributes nothing, whereas
                  # a restarted one either passes, or traps again on a REAL
                  # failure now that the quota wall is distinguished from a
                  # build break (--run-backend-worker).
                  t_sleep_max_s="${WORKER_TRAP_SLEEP_MAX_S:-7200}"
                  _slept=0
                  while [ -f "$t_reqdir/sleeping-$t_name" ]; do
                    if [ "$_slept" -ge "$t_sleep_max_s" ]; then
                      echo "[$(date +%FT%T)] $t_name TRAP WAKE TIMEOUT after ${_slept}s (max ${t_sleep_max_s}s) — exiting so the supervisor restarts and it re-gates. Marker left for the estree worker to clear." >> "$WORKSPACE/loop-frontend-or-backend-$t_name.log" 2>/dev/null || true
                      exit 0
                    fi
                    sleep 60
                    _slept=$((_slept + 60))
                  done
                  echo "[$(date +%FT%T)] $t_name woke (sleeping-$t_name cleared after ${_slept}s)" >> "$WORKSPACE/loop-frontend-or-backend-$t_name.log" 2>/dev/null || true
                  exit 0 ;;
  --frontend-worker-once) # internal: ONE iteration of the <lang> frontend
                  # worker loop (the deployed run_frontend_worker.sh body:
                  # wait → make test → commit scope changes when green),
                  # minus the lease yield, pi-fix and sleep. The triage
                  # worker runs this when the frontend worker isn't running,
                  # so its build/fix pipeline doesn't stall. Red gates go
                  # through the triage escalation (no pi-fix from takeover).
                  shift; fw_lang="$1"; fw_dir="$FT/$fw_lang"
                  [ -d "$fw_dir" ] || { echo "[$fw_lang] no frontend dir — skip"; exit 0; }
                  cd "$WORKSPACE" || exit 1
                  fw_changes=$(git status --porcelain 2>/dev/null \
                              | awk '/^.. /{print $2}' \
                              | awk -v d="${fw_dir#$WORKSPACE/}" '$0 ~ "^"d"/" || $0 ~ /^harness\//' || true)
                  if [ -z "$fw_changes" ]; then
                    echo "[$(date +%FT%T)] frontend $fw_lang: worker not running, no scope changes — skipping"
                    exit 0
                  fi
                  echo "[$(date +%FT%T)] frontend $fw_lang: worker not running, triage taking over (gate/commit)"
                  bash "$WORKSPACE/setup_backends.sh" --wait 2>&1 || true
                  rc=0
                  if [ -f "$fw_dir/Makefile" ]; then
                    ( cd "$fw_dir" && make test ) 2>&1 || rc=$?
                  else
                    # no Makefile gate — build only (the fixed arg order:
                    # --noop-gated <kind=frontend> <lang>)
                    bash "$WORKSPACE/setup_backends.sh" --noop-gated frontend "$fw_lang" 2>/dev/null >/dev/null \
                      && eval "$(bash "$WORKSPACE/setup_backends.sh" --noop-gated frontend "$fw_lang")" 2>&1 || rc=$?
                  fi
                  if [ $rc -eq 0 ]; then
                    git add $fw_changes 2>/dev/null || true
                    git commit -m "frontend $fw_lang: gate green (triage takeover)" 2>/dev/null || true
                  else
                    echo "[$(date +%FT%T)] frontend $fw_lang: gate FAILED — leaving for triage escalation (no pi-fix from takeover)"
                  fi
                  exit 0 ;;
  --backend-worker-once) # internal: ONE iteration of the <lang> backend
                  # worker loop: lease-yield → wait → flock'd backend gate
                  # → commit scoped changes when green. NO pi-fix / trap —
                  # those belong to the long-running worker; red gates go
                  # through the triage escalation. The triage worker runs
                  # this when the backend worker isn't running.
                  shift; bw_lang="$1"; bw_dir="$BT/$bw_lang"
                  [ -d "$bw_dir" ] || { echo "[$bw_lang] no worktree — skip"; exit 0; }
                  # a live lease means a desktop runs this slot — yield
                  if [ -f "$WORKSPACE/.leases/$bw_lang" ]; then
                    echo "[$(date +%FT%T)] backend $bw_lang: leased — skipping takeover"
                    exit 0
                  fi
                  cd "$bw_dir" || exit 1
                  bw_changes=$(git -C "$WORKSPACE" status --porcelain 2>/dev/null \
                              | awk '/^.. /{print $2}' \
                              | awk -v d="${bw_dir#$WORKSPACE/}" '$0 ~ "^"d"/" || $0 ~ /^harness\//' || true)
                  if [ -z "$bw_changes" ]; then
                    echo "[$(date +%FT%T)] backend $bw_lang: worker not running, no scope changes — skipping"
                    exit 0
                  fi
                  echo "[$(date +%FT%T)] backend $bw_lang: worker not running, triage taking over (gate/commit)"
                  bash "$WORKSPACE/setup_backends.sh" --wait 2>&1 || true
                  # `if` condition, not `cmd; rc=$?` — set -e would kill the
                  # takeover on a failing gate before rc can be examined.
                  # `flock -o` closes the lock fd in the gate: see the
                  # worker-loop site above for why a leaked holder wedges
                  # every later gate. -o needs flock's FILE form.
                  if flock -o "$WORKSPACE/.gate.lock" \
                       bash "$WORKSPACE/setup_backends.sh" --backend-gate "$bw_lang" 2>&1; then
                    rc=0
                  else
                    rc=$?
                  fi
                  if [ $rc -eq 0 ]; then
                    # never commit conflict markers
                    if grep -lE '^(<<<<<<<|=======|>>>>>>>)' $bw_changes 2>/dev/null | command grep -q .; then
                      echo "[$(date +%FT%T)] backend $bw_lang: conflict markers — NOT committing"
                    elif echo "$bw_changes" | command grep -q '^harness/'; then
                      # shared-infra edits must not regress the core corpus
                      if (cd "$WORKSPACE" && perl fail-estree --gate >/dev/null 2>&1); then
                        git -C "$WORKSPACE" add $bw_changes 2>/dev/null || true
                        git -C "$WORKSPACE" commit -m "backend $bw_lang: gate pass (triage takeover)" 2>/dev/null || true
                      else
                        echo "[$(date +%FT%T)] backend $bw_lang: harness edits regress the core corpus — NOT committing"
                      fi
                    else
                      git -C "$WORKSPACE" add $bw_changes 2>/dev/null || true
                      git -C "$WORKSPACE" commit -m "backend $bw_lang: gate pass (triage takeover)" 2>/dev/null || true
                    fi
                  else
                    echo "[$(date +%FT%T)] backend $bw_lang: gate FAILED — leaving for triage escalation (no pi-fix from takeover)"
                  fi
                  exit 0 ;;
  --noop-gated)   # internal: print the gated build cmd and exit (for the
                  # frontend worker's self-test). Usage: setup_backends.sh --noop-gated <kind> <lang>
                  # $1=--noop-gated, $2=<kind>, $3=<lang>
                  kind="$2"; lang="$3"
                  build_cmd "$kind" "$lang"
                  exit 0 ;;
esac

case "$MODE" in
  setup|frontends)
    if [ "$MODE" = setup ]; then
      LANGS="${*:-$DEFAULT_BACKEND_LANGS}"
      echo "=== setup: backends=$LANGS ==="
      for l in $LANGS; do ensure_worktree "$l"; ensure_js_backends_symlink "$l"; scaffold "$l"; done
    else
      LANGS="${*:-$DEFAULT_FRONTEND_LANGS}"
      echo "=== setup: frontends=$LANGS ==="
      for l in $LANGS; do scaffold_frontend "$l"; done
    fi
    ;;
  sync)   LANGS="${*:-$DEFAULT_BACKEND_LANGS}"; for l in $LANGS; do sync_worktree "$l"; ensure_js_backends_symlink "$l"; done ;;
  check)  LANGS="${*:-}"; if [ -z "$LANGS" ]; then LANGS="$(ls -d "$BT"/*/ 2>/dev/null | xargs -n1 basename | tr '\n' ' ')"; fi; bad=0; for l in $LANGS; do
            [ "$l" = "--gate" ] && continue
          dir="$BT/$l"; link="$BT/$l/js-backends"
            if [ ! -d "$dir" ]; then echo "  [$l] MISSING worktree"; bad=$((bad+1)); continue; fi
            if [ "$l" = "go" ]; then echo "  [$l] OK (real copy, template)"; continue; fi
            if [ ! -L "$link" ]; then echo "  [$l] NOT A SYMLINK: $link"; bad=$((bad+1)); continue; fi
            if [ "$(readlink "$link")" != "../../js-backends" ]; then echo "  [$l] WRONG TARGET: $(readlink "$link")"; bad=$((bad+1)); continue; fi
            if [ ! -d "$link/" ]; then echo "  [$l] BROKEN SYMLINK"; bad=$((bad+1)); continue; fi
            echo "  [$l] OK (symlink -> ../../js-backends)"
          done
          [ "$bad" -eq 0 ] || exit 1 ;;
  remove) LANGS="${*:-$DEFAULT_BACKEND_LANGS}"; for l in $LANGS; do remove_worktree "$l"; done ;;
  build)        do_build "$SCOPE" ;;
  start-workers) do_start_workers ;;
  start-frontend-workers) do_start_frontend_workers ;;
esac

case "$MODE" in
  setup|frontends)
    echo
    echo "Ready:"
    [ "$MODE" = setup ] && git -C "$SUB" worktree list
    echo
    echo "Build (parallel, load-gated):   $0 --build [backends|frontends|all]"
    echo "Start scoped workers:            $0 --start-workers"
    echo "Sync main in:                    $0 --sync"
    echo "Remove:                          $0 --remove"
    ;;
esac
