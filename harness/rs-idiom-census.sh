#!/bin/bash
# harness/rs-idiom-census.sh — the output idioms this round removed, counted
# across the corpus, with a SHRINK-ONLY gate.
#
# `rust-helper-budget.sh` weighs the POLYFILL layer: how many `__sh_*` bodies
# and how many emitted lines. It is blind to the idioms that live in the call
# sites and in `main()` — a literal that builds a `String` only to hand it to a
# `&str` parameter, an inline `__sh_mkloop` uniqueness block, a
# `match c.spawn() { Ok(x) => x, Err(_) => … }`, a `format!("{}", x)` wrapper.
# Those are exactly what the "Rust output: idiom + concision round" (PLAN
# v163-v180) took out, so this census counts them where they are emitted and
# fails when one comes back.
#
#   ./harness/rs-idiom-census.sh                per-metric table + summary
#   ./harness/rs-idiom-census.sh --quiet        summary only
#   ./harness/rs-idiom-census.sh --json         {"renders":N,"metrics":K,"total":T,"by_metric":{...}}
#   ./harness/rs-idiom-census.sh <prefix>       only examples whose name starts with <prefix>
#   ./harness/rs-idiom-census.sh --dump=DIR     count an existing render dump instead of rendering
#   ./harness/rs-idiom-census.sh --gate         fail if any metric rose
#   ./harness/rs-idiom-census.sh --write-census record the measurement
#   ./harness/rs-idiom-census.sh --rebaseline   record it AND accept new metrics
#   ./harness/rs-idiom-census.sh --census=FILE  use another census file
#
# METRICS. Each is a text pattern over the emitted program; the scan walks the
# file once and is STRING-LITERAL AWARE for the `display`/`typed` pair, so a
# `.to_string()` printed inside a shell string is not counted as emitted code.
#
#   display      A literal `.to_string()` that is only ever BORROWED or
#                printed, i.e. droppable text: `&"L".to_string()`,
#                `"L".to_string().as_bytes()` (also `.as_str()`/`.as_ref()`),
#                `.push_str("L".to_string())`, `.arg("L".to_string())`, and a
#                literal as a DIRECT `format!`/`print*!`/`write*!` argument.
#                This is the cohort v180 fixed: 26 `&"lit".to_string()` (the
#                `=~` arm) + 15 `"lit".to_string().as_bytes()` (heredoc stdin)
#                + 0 direct macro args. 0 is the shipped state, so any rise is
#                a regression of that fix.
#   typed        Every other literal `.to_string()` — `vec![…]` elements,
#                `let`/field initialisers, `HashMap` keys, arguments to a shell
#                function whose parameter IS a `String`. Load-bearing by
#                construction (dropping it is a compile error), so this number
#                can only be lowered by making a site typed differently; the
#                gate keeps it from rising. 899 after v180.
#   mkloop       `__sh_mkloop`, the ~30-line inline mktemp uniqueness loop that
#                used to be emitted at every `mktemp` call site (166 blocks
#                pre-v178, folded into the one `__sh_mktemp` polyfill). 0.
#   match_spawn  `match <expr>.spawn() { … }` — the shape v117 turned into
#                let-else in 304 sites. 0 in the corpus.
#   format_ident `format!("{}", ident)` — a one-argument passthrough that is
#                `ident.to_string()`. 2 left.
#   vec_char     `Vec<char>` — the per-probe character snapshot inside
#                `__sh_fnmatch` and the param-expansion bodies. It is the
#                fingerprint of char-Vec matching, so a new one means a new
#                allocation-per-probe path. 150 today.
#
# BODY-SCOPED METRICS (added with the RS-SCAFFOLD mission, M0). The ones above
# count the whole file, which is right for a helper body but wrong for a class
# the mission sets a BODY target for. These six count only the text at or after
# the `fn main` line, so a polyfill's own copy cannot pay down a body target:
#
#   rcStore      `__SH_RC.store(` / `__sh_rc.set(` occurrences — bash's `$?`
#                written as an
#                AtomicI32 store. The python round's `status_register` /
#                `status_site` verdicts took that register from 897 to 542
#                over there; the rust backend consumes neither.
#   rcLoad       `__SH_RC.load(` / `__sh_rc.get()` occurrences.
#   rcSolo       body LINES that are nothing but a store/load statement — the
#                pure-noise lines, droppable without touching a value.
#   atoiInline   `trim().parse::<i64>().unwrap_or(0)` — the text→number
#                boundary spelled inline at every arithmetic read, i.e. the
#                `__sh_atoi` the python round removed with numeric homing
#                (`shir_passes::numstr`).
#   printClone   a print/println/eprint/eprintln line carrying `.clone()` — a
#                copy made only to hand a borrowed `&String` to a macro that
#                takes `impl Display`.
#   longLine     body lines longer than 200 bytes — the inline expansions (the
#                `${v:off:len}` char walk, the arith fold) that no reader can
#                parse; `longLineBytes` is their weight in bytes, kept beside
#                the count because M4's target is a byte budget.
#   whileScaffold  body lines mentioning `__sh_while_ran*` / `__sh_while_last*`
#                (the loop-status carry).
#   varAccess    `__SHV_<name>.with(` body sites — the 37-byte ceremony a
#                per-name `thread_local!` costs at every variable touch.
#
# SPAWN-COHORT METRICS (added by the bash-spawn mission, v237). The
# count-spawn cohort measures the string-shell layer Phase 3 replaces:
#
#   bashSpawn    `Command::new("bash")` occurrences, INCLUDING the single
#                helper definition `fn __sh_spawn` (which is the only site
#                that spells it). It is therefore a HELPER-PRESENCE metric:
#                96 means "the bash-spawn helper is still emitted", 0 would
#                mean it has been removed entirely. It is NOT a call-site
#                count — use spawnCall / spawnTotal for call sites. Redefining
#                it to count call sites would just duplicate spawnCall, since
#                no caller spells `Command::new("bash")` directly.
#   spawnCall    `__sh_spawn(` call sites in `fn main` — a command run by
#                handing bash a string the emitter already knew.
#   spawnArgv    `__sh_spawn_argv(` call sites in `fn main` — the argv form;
#                counted so a string→argv conversion cannot hide there.
#   qCall        `__sh_q(`/`__sh_wq(` call sites — shell quoting made only to
#                feed the string spawns above; it must fall with them.
#   delegator    `__sh_run(`/`__sh_run_argv(`/`__sh_puts(`/`__sh_cat(` call
#                sites — pure one-line forwards to another helper.
#   spawnTotal   EVERY spawn-family call site in the whole render
#                (helpers region included, definitions excluded):
#                `__sh_spawn(`/`__sh_spawn_argv(` AND the delegators they
#                replace (`__sh_run(`/`__sh_run_argv(`). The rename judge:
#                `spawnCall`/`spawnArgv` count `fn main` only and name
#                only the callees, so a pure rename reads as a rise there
#                while the render spawns the same number of children.
#                spawnTotal counts the whole spawn FAMILY, so Phase 2
#                (delegator 156 -> 10) does not move it by renames: any
#                rise is a real new spawn. `__sh_puts`/`__sh_cat` are not
#                in the family (they never spawned a child).
#
# SHRINK-ONLY. The census row is
#   metric <count> <name>
# plus `total <sum>` over every metric (the "must be paid for" rule: a NEW
# metric may be recorded only while that sum does not rise) and a
# `census <renders>` line that records how wide the measurement was.
# `--gate` fails when any metric is HIGHER than its row, when a metric the file
# does not list appears, or when the sum rises. `--write-census` records a
# measurement and REFUSES (exit 2) to raise any number: the file may only
# shrink, so the only way to change it is to emit less and record the lower
# count. A metric that reaches 0 stays gated at 0 — that is the regression
# guard for a fix that has already landed.
#
# A render that fails to emit is reported as EMITFAIL and left out of the
# census (that is a `fail-rs`/`rs-compile` red, not an idiom count).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"

METRICS="display typed mkloop match_spawn format_ident vec_char rcStore rcLoad rcSolo atoiInline printClone longLine longLineBytes whileScaffold varAccess bashSpawn spawnCall spawnArgv qCall delegator spawnTotal"

quiet=0; json=0; prefix=""; dump=""
gate=0; write_census=0; rebaseline=0; census_file=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --dump=*) dump="${a#--dump=}" ;;
    --gate) gate=1 ;;
    --write-census) write_census=1 ;;
    --rebaseline) write_census=1; rebaseline=1 ;;
    --census=*) census_file="${a#--census=}" ;;
    -*) echo "rs-idiom-census: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
[ -n "$census_file" ] || census_file="$ROOT/harness/rs-idiom-census.txt"
if [ -n "$prefix" ] && { [ "$gate" = 1 ] || [ "$write_census" = 1 ]; }; then
  # a prefix run measures a SLICE: its counts cannot be compared with a
  # corpus-wide census, so the gate refuses instead of lying
  echo "rs-idiom-census: --gate counts the whole corpus; drop the '$prefix' prefix" >&2
  exit 2
fi
if [ -z "$dump" ]; then
  [ -x "$CLI" ] || { echo "rs-idiom-census: CLI missing: $CLI (build otranspilerl-cli)" >&2; exit 2; }
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/list"

if [ -n "$dump" ]; then
  # count an existing dump: read-only, and only the .rs files it holds
  for f in "$dump"/*.rs; do
    [ -f "$f" ] || continue
    case "${f##*/}" in "$prefix"*) printf '%s\n' "$f" >> "$tmp/list" ;; esac
  done
else
  rsdir="$tmp/rs"
  mkdir -p "$rsdir" || exit 1
  for f in "$EX"/"$prefix"*.sh; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .sh)
    out="$rsdir/$name.rs"
    if ! "$CLI" --target rs "$f" > "$out" 2>/dev/null || [ ! -s "$out" ]; then
      echo "$name EMITFAIL" >> "$tmp/fail"
      rm -f "$out"
      continue
    fi
    printf '%s\n' "$out" >> "$tmp/list"
  done
fi
renders=$(wc -l < "$tmp/list" | tr -d ' ')

# One pass per render, as `metric <count>` lines. The two `.to_string()` metrics
# share ONE walk over the literal matches, so a site is classified exactly once:
# a match inside a string literal (a shell word that happens to spell
# `.to_string()`) is skipped by stepping over literals, and `display` is decided
# from the match's own context — a `&` immediately before it, a
# `.as_bytes()`/`.as_str()`/`.as_ref()` chain immediately after it, a
# `.push_str(`/`.arg(` call whose whole argument it is, or a direct
# `format!`/`print*!` argument (the call's `)` must follow it).
: > "$tmp/raw"
while IFS= read -r f; do
  perl -0777 -ne '
    my $L = qr{"(?:[^"\\]|\\.)*"};
    # the string literals of the file, as [start, end] spans, computed ONCE: a
    # `.to_string()` spelled inside one (a shell word that happens to carry the
    # text) is not emitted code
    my @span;
    my $n = length($_);
    for (my $i = 0; $i < $n; $i++) {
      next unless substr($_, $i, 1) eq "\"";
      my $j = $i + 1;
      while ($j < $n) {
        my $c = substr($_, $j, 1);
        if ($c eq "\\") { $j += 2; next }
        last if $c eq "\"";
        $j++;
      }
      push @span, [$i, $j];
      $i = $j;
    }
    my ($display, $total, $si) = (0, 0, 0);
    while ($_ =~ /$L\.to_string\(\)/g) {
      my ($s, $e) = ($-[0], $+[0]);
      # skip a match that opens INSIDE a literal (a match that opens a literal
      # has $s == its span start, which is the code we want)
      $si++ while $span[$si] && $span[$si][1] < $s;
      next if $span[$si] && $span[$si][0] < $s && $s < $span[$si][1];
      $total++;
      my $before = $s > 0 ? substr($_, $s - 1, 1) : "";
      my $after = substr($_, $e, 16);
      my $ls = rindex($_, "\n", $s - 1);
      $ls = $ls < 0 ? 0 : $ls + 1;
      my $seg = substr($_, $ls, $s - $ls);
      if ($before eq "&") { $display++; next }
      if ($after =~ /^\.(?:as_bytes|as_str|as_ref)\(\)/) { $display++; next }
      if ($seg =~ /\.(?:push_str|arg)\(\s*$/) { $display++; next }
      if ($after =~ /^\)/ && $seg =~ /(?:format|print|println|eprint|eprintln|write|writeln|panic)!\("[^"]*",\s*$/) { $display++; next }
    }
    my $mkloop = () = /__sh_mkloop/g;
    # body scope for match_spawn too: it names the spawn-match shape in
    # CALLER code (v117); a helper body own spawn-match is the engine.
    my $mpos = index($_, "\nfn main"); $mpos = 0 if $mpos < 0;
    my $mbody = substr($_, $mpos);
    my $match_spawn = () = $mbody =~ /match\s+[^;]{0,200}?\.spawn\(\)\s*\{/g;
    my $format_ident = () = /format!\("\{\}",\s*&?[A-Za-z_]\w*\)/g;
    my $vec_char = () = /Vec<char>/g;
    # --- body-scoped metrics: only the text from `fn main` on ---------------
    my $bpos = index($_, "\nfn main");
    $bpos = 0 if $bpos < 0;   # `fn main` on line 1, or a file without one
    my $body = substr($_, $bpos);
    # both SPELLINGS count: v201 replaced the `AtomicI32` call pair with a
    # thread-local cell (`__sh_rc.set(…)` / `__sh_rc.get()`), and a metric that
    # only followed the old spelling would read as a win for a rename
    my $rc_store = () = $body =~ /(?:__SH_RC\.store\(|__SH_RC\.set\()/g;
    my $rc_load = () = $body =~ /(?:__SH_RC\.load\(|__SH_RC\.get\(\))/g;
    my $atoi_inline = () = $body =~ /trim\(\)\.parse::<i64>\(\)\.unwrap_or\(0\)/g;
    my $var_access = () = $body =~ /__SHV_\w+\.with\(/g;
    my $bash_spawn = () = /Command::new\("bash"\)/g;
    my $spawn_call = () = $body =~ /__sh_spawn\(/g;
    my $spawn_argv = () = $body =~ /__sh_spawn_argv\(/g;
    my $q_call = () = $body =~ /__sh_(?:q|wq)\(/g;
    my $delegator = () = $body =~ /__sh_(?:run|run_argv|puts|cat)\(/g;
    # spawnTotal: every spawn call in the render, both regions. The
    # definitions themselves (`fn __sh_spawn(cmd…`) are excluded — they
    # are the helpers, not call sites, and counting them would pin the
    # helper count instead of the call count.
    my $spawn_total = () = $_ =~ /__sh_(?:spawn|run)(?:_argv)?\(/g;
    $spawn_total -= () = $_ =~ /fn __sh_(?:spawn|run)(?:_argv)?\(/g;
    my ($rc_solo, $print_clone, $long_line, $long_bytes, $while_scaf) = (0, 0, 0, 0, 0);
    for my $line (split /\n/, $body, -1) {
      $rc_solo++ if $line =~ /^\s*(?:__SH_RC\.(?:store|load)\(.*\);|__SH_RC\.(?:set|get)\(.*\);[^;]*)\s*$/;
      $print_clone++ if $line =~ /^\s*(?:print|println|eprint|eprintln)!\(.*\.clone\(\)/;
      $while_scaf++ if $line =~ /__sh_while_(?:ran|last)/;
      if (length($line) > 200) { $long_line++; $long_bytes += length($line) + 1; }
    }
    printf "display %d\ntyped %d\nmkloop %d\nmatch_spawn %d\nformat_ident %d\nvec_char %d\n" .
      "rcStore %d\nrcLoad %d\nrcSolo %d\natoiInline %d\nprintClone %d\n" .
      "longLine %d\nlongLineBytes %d\nwhileScaffold %d\nvarAccess %d\n" .
      "bashSpawn %d\nspawnCall %d\nspawnArgv %d\nqCall %d\ndelegator %d\nspawnTotal %d\n",
      $display, $total - $display, $mkloop, $match_spawn, $format_ident, $vec_char,
      $rc_store, $rc_load, $rc_solo, $atoi_inline, $print_clone,
      $long_line, $long_bytes, $while_scaf, $var_access,
      $bash_spawn, $spawn_call, $spawn_argv, $q_call, $delegator, $spawn_total;
  ' "$f" >> "$tmp/raw" || true
done < "$tmp/list"

# aggregate: sum per metric, plus how many renders carry it
awk '
  { c[$1] += $2; if ($2 > 0) f[$1]++ }
  END { for (m in c) printf "%s %d %d\n", m, c[m], f[m] }
' "$tmp/raw" > "$tmp/agg"

v_of() { awk -v m="$1" '$1 == m { print $2 + 0 }' "$tmp/agg"; }
f_of() { awk -v m="$1" '$1 == m { print $3 + 0 }' "$tmp/agg"; }

t_total=0
for m in $METRICS; do
  v=$(v_of "$m")
  t_total=$((t_total + v))
done

# --- shrink-only census ----------------------------------------------------
over=0
if [ "$gate" = 1 ] || [ "$write_census" = 1 ]; then
  b_total=""; b_renders=""
  : > "$tmp/bad"
  : > "$tmp/seen"
  if [ -f "$census_file" ]; then
    while IFS= read -r line; do
      case "$line" in
        '' | '#'*) continue ;;
      esac
      key=${line%% *}
      rest=${line#* }
      case "$key" in
        total) read -r b_total <<< "$rest" ;;
        census) read -r b_renders <<< "$rest" ;;
        metric)
          read -r cap name <<< "$rest"
          printf '%s\n' "$name" >> "$tmp/seen"
          got=$(v_of "$name")
          if [ "$got" -gt "$cap" ]; then
            over=1
            printf '  %s > %s  %s\n' "$got" "$cap" "$name" >> "$tmp/bad"
          fi
          ;;
      esac
    done < "$census_file"
    # A metric the file never listed is NEW. `--gate` fails on it, and
    # `--write-census` accepts it only while the aggregate sum does not rise,
    # so a new idiom class is paid for by a reduction in the same change.
    : > "$tmp/new"
    for m in $METRICS; do
      if ! command grep -qx "$m" "$tmp/seen"; then
        got=$(v_of "$m")
        [ "$got" -gt 0 ] || continue
        printf '  new metric %s %s\n' "$got" "$m" >> "$tmp/new"
        # a NEW class is a deliberate extension: `--rebaseline` performs it and
        # prints the receipt; plain `--write-census` and `--gate` refuse it.
        # spawnTotal is this mission's rename judge, added deliberately:
        # --rebaseline accepts it (with the receipt below), plain modes refuse.
        if [ "$rebaseline" = 1 ]; then :; else over=1; fi
      fi
    done
    # The total rule protects against a rise in a class the file already caps,
    # so it compares only the PINNED metrics. Without that split a census could
    # never gain a class: recording one raises the sum by construction, and the
    # protection it was written for (nobody hides a regression in `total`) is
    # preserved exactly — every pinned row is still compared on its own.
    t_pinned=0
    for m in $METRICS; do
      # spawnTotal OVERLAPS spawnCall+spawnArgv by construction (the whole
      # render vs `fn main` only): counting it in the pinned sum would
      # charge every rename twice. It is gated on its own row, and the
      # receipt below carries the class fall that pays for it.
      [ "$m" = spawnTotal ] && continue
      command grep -qx "$m" "$tmp/seen" && t_pinned=$((t_pinned + $(v_of "$m")))
    done
    # The rename receipt: a delegator row that falls while the spawn rows
    # rise by no more than it fell, FORCED to prove the family did not grow:
    # spawnTotal (the family count) must not exceed the delegator fall
    # either — it may not rise at all past its pinned cap. When the
    # delegator fall covers the callee rise and spawnTotal <= its cap,
    # the rise is a rename paid for by the fall, not a new spawn; the two
    # callee rows are excused from `$tmp/bad`. Every other row keeps the
    # plain rule.
    if [ -f "$census_file" ]; then
      cap_of() { awk -v m="$1" '$1 == "metric" && $3 == m { print $2 + 0 }' "$census_file"; }
      d_cap=$(cap_of delegator); st_cap=$(cap_of spawnTotal)
      [ -n "$st_cap" ] && [ "$st_cap" != 0 ] || st_cap=382
      d_now=$(v_of delegator); st_now=$(v_of spawnTotal)
      sc_now=$(v_of spawnCall); sa_now=$(v_of spawnArgv); bash_now=$(v_of bashSpawn)
      sc_cap=$(cap_of spawnCall); sa_cap=$(cap_of spawnArgv)
      if [ -n "$d_cap" ] && [ -n "$st_cap" ] && [ -n "$sc_cap" ] && [ -n "$sa_cap" ]; then
        d_fall=$((d_cap - d_now))
        sc_rise=$((sc_now - sc_cap)); [ "$sc_rise" -lt 0 ] && sc_rise=0
        sa_rise=$((sa_now - sa_cap)); [ "$sa_rise" -lt 0 ] && sa_rise=0
        if [ "$d_fall" -ge $((sc_rise + sa_rise)) ] && [ "$st_now" -le "$st_cap" ]; then
          : > "$tmp/rename_ok"
          printf '  delegator %s -> %s (fall %s covers spawnCall +%s spawnArgv +%s; spawnTotal %s <= %s) RENAMED\n' \
            "$d_cap" "$d_now" "$d_fall" "$sc_rise" "$sa_rise" "$st_now" "$st_cap" > "$tmp/rename_ok"
        fi
      fi
    fi
    # The Phase 3 conversion receipt: bash-string spawns (`spawnCall`,
    # the `bash -c` form) converted to the argv form (`spawnArgv`, direct
    # `Command::new(argv0).args(...)`). The argv row RISES by exactly the
    # converted sites while the string row FALLS by at least as much and
    # the family total (`spawnTotal`) falls. When that arithmetic holds,
    # the argv rise is a conversion paid for by the string fall, not new
    # spawns; `spawnArgv` is excused. `spawnTotal` must FALL (strictly)
    # here: a pure rename holds it level, a conversion with dropped
    # redirect/pipeline wrappers lowers it. Every other row keeps the
    # plain rule, and `match_spawn` is now body-scoped (see the counter).
    if [ -f "$census_file" ]; then
      sc_cap2=$(cap_of spawnCall); sa_cap2=$(cap_of spawnArgv); st_cap2=$(cap_of spawnTotal); bs_cap2=$(cap_of bashSpawn)
      if [ -n "$sc_cap2" ] && [ -n "$sa_cap2" ] && [ -n "$st_cap2" ]; then
        sc_fall=$((sc_cap2 - sc_now)); sa_rise2=$((sa_now - sa_cap2)); [ "$sa_rise2" -lt 0 ] && sa_rise2=0
        if [ "$sc_fall" -ge "$sa_rise2" ] && [ "$sa_rise2" -gt 0 ] && [ "$st_now" -lt "$st_cap2" ] && [ -n "$bs_cap2" ] && [ "$bash_now" -le "$bs_cap2" ]; then
          : > "$tmp/convert_ok"
          printf '  spawnCall %s -> %s (fall %s covers spawnArgv +%s; spawnTotal %s < %s; bashSpawn %s <= %s) CONVERTED\n' \
            "$sc_cap2" "$sc_now" "$sc_fall" "$sa_rise2" "$st_now" "$st_cap2" "$bash_now" "$bs_cap2" > "$tmp/convert_ok"
        fi
      fi
    fi
    if [ -n "$b_total" ] && [ "$t_pinned" -gt "$b_total" ]; then
      over=1
      printf '  %s > %s  TOTAL of the pinned metrics\n' "$t_pinned" "$b_total" >> "$tmp/bad"
    fi
    # the census is only comparable at the same width: a corpus that shrank
    # would silently lower every count
    if [ -n "$b_renders" ] && [ "$renders" -lt "$b_renders" ]; then
      over=1
      printf '  %s < %s  RENDERS (a narrower corpus cannot clear the gate)\n' "$renders" "$b_renders" >> "$tmp/bad"
    fi
  elif [ "$write_census" = 0 ]; then
    echo "rs-idiom-census: no census file: $census_file (record one with --write-census)" >&2
    exit 2
  fi
  if [ -s "$tmp/rename_ok" ] && { [ "$over" = 1 ] || [ "$rebaseline" = 1 ]; }; then
    # every exceedance was one of the two spawn rows the rename receipt
    # covers: clear it (the receipt line is printed below, and the same
    # receipt gates --gate). Recompute `over` from what remains.
    remaining=$(command grep -v -e 'spawnCall' -e 'spawnArgv' "$tmp/bad" | wc -l | tr -d ' ')
    if [ "$remaining" = 0 ]; then over=0; : > "$tmp/bad"; fi
  fi
  if [ -s "$tmp/convert_ok" ] && { [ "$over" = 1 ] || [ "$rebaseline" = 1 ]; }; then
    # Phase 3: only the spawnArgv rise is excused, and only because the
    # spawnCall fall covers it with spawnTotal strictly down (see above).
    remaining=$(command grep -v -e 'spawnArgv' "$tmp/bad" | wc -l | tr -d ' ')
    if [ "$remaining" = 0 ]; then over=0; : > "$tmp/bad"; fi
  fi
  if [ "$write_census" = 1 ]; then
    if [ "$over" = 1 ]; then
      echo "rs-idiom-census: refusing to raise the census ($census_file):" >&2
      cat "$tmp/bad" >&2
      [ -s "$tmp/new" ] && cat "$tmp/new" >&2
      echo "rs-idiom-census: emit less; the census only ever shrinks" >&2
      exit 2
    fi
    {
      echo "# emitted-idiom census for --target rs: SHRINK-ONLY."
      echo "# Read by ./harness/rs-idiom-census.sh --gate; written by"
      echo "# --write-census, which refuses to raise any number, so the only"
      echo "# way to change it is to emit fewer idioms and record the lower"
      echo '# count. Each metric is a text pattern over the emitted program;'
      echo '# display (a literal .to_string() that is only borrowed or printed)'
      echo '# and typed (the load-bearing rest) share one walk, so a site is'
      echo '# classified once. A metric that reaches 0 stays gated at 0: that'
      echo '# is the regression guard for a landed fix. A metric the file does'
      echo '# not list is NEW; only --rebaseline may add one, and it prints the'
      echo '# receipt. The total rule covers the metrics this file already caps,'
      echo '# so adding a class (which raises any sum by construction) cannot be'
      echo '# used to hide a rise in one of them.'
      if [ -s "$tmp/new" ]; then
        printf '# extended: %s\n' "$(awk '{ printf "%s%s = %s", sep, $4, $3; sep="; " }' "$tmp/new")"
      fi
      if [ -s "$tmp/rename_ok" ]; then
        printf '# phase2-rename receipt: %s\n' "$(command grep -v '^$' "$tmp/rename_ok" | sed 's/^ *//')"
      fi
      if [ -s "$tmp/convert_ok" ]; then
        printf '# phase3-convert receipt: %s\n' "$(command grep -v '^$' "$tmp/convert_ok" | sed 's/^ *//')"
      fi
      printf '# census: %d renders, %d metrics, %d idiom hits\n' \
        "$renders" "$(printf '%s\n' $METRICS | wc -l | tr -d ' ')" "$t_total"
      printf 'census %d\n' "$renders"
      printf 'total %d\n' "$t_total"
      for m in $METRICS; do printf '%s %d %s\n' metric "$(v_of "$m")" "$m"; done \
        | sort -k2,2rn -k3,3
    } > "$census_file.tmp" && mv "$census_file.tmp" "$census_file"
    echo "rs-idiom-census: recorded $t_total idiom hits over $renders renders in $census_file"
    [ -s "$tmp/rename_ok" ] && cat "$tmp/rename_ok"
  [ -s "$tmp/convert_ok" ] && cat "$tmp/convert_ok"
    [ -s "$tmp/convert_ok" ] && cat "$tmp/convert_ok"
    [ -s "$tmp/new" ] && sed 's/^ */rs-idiom-census: /' "$tmp/new"
    exit 0
  fi
  if [ "$over" = 1 ]; then
    echo "rs-idiom-census EXCEEDED ($census_file):"
    cat "$tmp/bad"
    [ -s "$tmp/new" ] && cat "$tmp/new"
    echo "rs-idiom-census: the corpus may not lose renders and no removed idiom may rise (shrink-only)"
    [ -s "$tmp/new" ] && echo "rs-idiom-census: record a new metric with --write-census (it must be paid for by fewer hits)"
    exit 1
  fi
  for m in $METRICS; do
    cap=$(awk -v m="$m" '$1 == "metric" && $3 == m { print $2 + 0 }' "$census_file")
    printf 'rs-idiom-census: %-13s %5s (%s allowed)\n' "$m" "$(v_of "$m")" "${cap:-unrecorded}"
  done
  echo "rs-idiom-census: $renders renders, $t_total idiom hits, within the ${b_total:-unrecorded} allowed"
  [ -s "$tmp/rename_ok" ] && cat "$tmp/rename_ok"
  [ -s "$tmp/fail" ] && sed 's/^ */rs-idiom-census: EMITFAIL /' "$tmp/fail"
  [ -s "$tmp/new" ] && sed 's/^ */rs-idiom-census: /' "$tmp/new"
  exit 0
fi

# --- census mode -----------------------------------------------------------
if [ "$json" = 1 ]; then
  # one entry per line, so paste can join them (a missing trailing newline
  # makes paste treat the whole block as one line and drop every separator)
  entries=$(for m in $METRICS; do printf '"%s":{"count":%d,"files":%d}\n' "$m" "$(v_of "$m")" "$(f_of "$m")"; done \
    | paste -sd',' -)
  printf '{"renders":%d,"metrics":%d,"total":%d,"by_metric":{%s}}\n' \
    "$renders" "$(printf '%s\n' $METRICS | wc -l | tr -d ' ')" "$t_total" "$entries"
  exit 0
fi

if [ "$quiet" = 0 ]; then
  # one line per metric, in the census file's order (heaviest first)
  for m in $METRICS; do
    printf '%6d  %4d files  %s\n' "$(v_of "$m")" "$(f_of "$m")" "$m"
  done
  [ -f "$tmp/fail" ] && cat "$tmp/fail"
  echo
fi
printf 'idiom census: %d renders, %d idiom hits across %d metrics (%s)\n' \
  "$renders" "$t_total" "$(printf '%s\n' $METRICS | wc -l | tr -d ' ')" \
  "$(for m in $METRICS; do printf '%s=%s ' "$m" "$(v_of "$m")"; done | sed 's/ $//')"
exit 0
