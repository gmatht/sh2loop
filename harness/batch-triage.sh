#!/usr/bin/env bash
# batch-triage.sh — run a list of (frontend, example, backend) pairs with
# the sweep's exact verdict semantics, printing PASS/FAIL-BACKEND/etc.
# usage: batch-triage.sh [pairs-file]  (default: stdin lines "fe ex be")
set -u
ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
CLI="$ROOT/otranspilerl/target/debug/otranspilerl-cli"
RUNNER="$ROOT/harness/estree-runner.mjs"
TRIAGE="${TRIAGE:-$ROOT/triage}"
norm() { tr -d '\r' | sed 's/[[:space:]]*$//' | awk 'NF'; }

# SESSION teardown + a BOUND for every render executed below. `timeout`
# signals only its direct child, and a rendered example can spawn a
# producer that outlives it (the corpus's 096_head_procsub.sh is
# `head <(while true; do echo .; sleep 1; done)`); with SIGPIPE ignored
# such a writer is reparented to init in a dead process group, where
# nothing can signal it, and it spins forever. kill-session.sh runs the
# command in its own session and sweeps that whole SESSION once the
# command is reaped. See harness/kill-session.sh.
KS="$ROOT/harness/kill-session.sh"
# The sh/perl/python/js arms previously ran with NO timeout at all, so a
# hang there parked the triage worker forever. TRIAGE_TMO bounds them
# like the arms that already had one; override per-call if needed.
TRIAGE_TMO=${TRIAGE_TMO:-20}
be_run() {  # be rendered-file [src-file] -> executed output
  local be="$1" rendered="$2" srcf="${3:-}" tmp; tmp=$(mktemp -d "$TRIAGE/.bt.XXXXXX")
  case "$be" in
    sh) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" bash "$rendered" ) < /dev/null 2>/dev/null;;
    perl) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" perl "$rendered" ) < /dev/null 2>/dev/null;;
    c) ( cd "$tmp" && cp "$rendered" main.c && cc main.c -o t 2>/dev/null && "$KS" timeout "$TRIAGE_TMO" ./t ) < /dev/null 2>/dev/null;;
    go) ( cd "$tmp" && cp "$rendered" main.go && "$KS" timeout "$TRIAGE_TMO" go run main.go ) < /dev/null 2>/dev/null;;
    python) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" python3 "$rendered" ) < /dev/null 2>/dev/null;;
    java) ( cd "$tmp" && cls=$(grep -oE 'public class [A-Za-z_][A-Za-z0-9_]*' "$rendered" | head -1 | awk '{print $3}') && cp "$rendered" "$cls.java" 2>/dev/null && "$KS" timeout "$TRIAGE_TMO" javac "$cls.java" 2>/dev/null timeout 15 javac "$cls.java" 2>/dev/null && timeout 15 java "$cls"timeout 15 javac "$cls.java" 2>/dev/null && timeout 15 java "$cls" "$KS" timeout "$TRIAGE_TMO" java "$cls" ) < /dev/null 2>/dev/null;;
    rust) ( cd "$tmp" && rustc "$rendered" -o t 2>/dev/null && "$KS" timeout "$TRIAGE_TMO" ./t ) < /dev/null 2>/dev/null;;
    # `--target js` emits an ES-MODULE FRAGMENT that references the `sh2`
    # runtime namespace but carries no import (estree-gen.mjs header); a bare
    # `node rendered.js` dies with "sh2 is not defined" before printing, which
    # is a phantom backend failure. js-run.mjs wraps it exactly as the estree
    # reference executor does (import sh2 + _init/_setAllowlist/_finish).
    js) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" node "$ROOT/harness/js-run.mjs" "$rendered" --source "$srcf" ) < /dev/null 2>/dev/null;;
  esac
  rm -rf "$tmp"
}

fe_emit() {  # fe example -> A1 json on stdout
  local fe="$1" ex="$2" bin
  case "$fe" in
    sh2perl) "$CLI" "$ROOT/sh2perl/examples/$ex" --source-lang sh --target shir --raw 2>/dev/null;;
    c-sh-go) bin="$ROOT/sh2perl/frontends/c-sh-go/c-sh-go";;
    cpp-sh-go) bin="$ROOT/sh2perl/frontends/cpp-sh-go/cpp-sh-go";;
    bat-sh-go) bin="$ROOT/sh2perl/frontends/bat-sh-go/bat-sh-go";;
    py-sh-go) bin="$ROOT/sh2perl/frontends/py-sh-go/py-sh-go";;
    perl-sh-go) bin="$ROOT/sh2perl/frontends/perl-sh-go/perl-sh-go";;
    posix-sh-go) bin="$ROOT/sh2perl/frontends/posix-sh-go/posix-sh-go";;
    zsh-sh-go) bin="$ROOT/sh2perl/frontends/zsh-sh-go/zsh-sh-go";;
    fish-sh-go) bin="$ROOT/sh2perl/frontends/fish-sh-go/fish-sh-go";;
    go-sh) bin="$ROOT/sh2perl/frontends/go-sh/go-sh";;
    powershell-sh-go) bin="$ROOT/sh2perl/frontends/powershell-sh-go/powershell-sh-go";;
    rust-frontend) bin="$ROOT/sh2perl/frontends/rust-frontend/target/release/rust-frontend"; [ -x "$bin" ] || bin="$ROOT/sh2perl/frontends/rust-frontend/target/debug/rust-frontend";;
    zig-sh-go) bin="$ROOT/sh2perl/frontends/zig-sh-go/zig-sh-go";;
  esac
  if [ -n "${bin:-}" ]; then
    local corpus="testdata"
    [ "$fe" = "cpp-sh-go" ] && corpus="testdata_cpp"
    "$bin" --shir "$ROOT/sh2perl/frontends/$fe/$corpus/$ex" --raw 2>/dev/null
  fi
}

fe_native() {  # fe example -> native output
  local fe="$1" ex="$2" tmp; tmp=$(mktemp -d "$TRIAGE/.bn.XXXXXX")
  case "$fe" in
    sh2perl|posix-sh-go) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" bash "$ROOT/sh2perl/examples/$ex" ) < /dev/null 2>/dev/null;;
    zsh-sh-go) ( cd "$ROOT/sh2perl/frontends/zsh-sh-go" && "$KS" timeout "$TRIAGE_TMO" zsh "$ex" ) < /dev/null 2>/dev/null;;
    fish-sh-go) ( cd "$ROOT/sh2perl/frontends/fish-sh-go" && "$KS" timeout "$TRIAGE_TMO" fish "$ex" ) < /dev/null 2>/dev/null;;
    go-sh) if grep -q 'func main()' "$ROOT/sh2perl/frontends/go-sh/testdata/$ex"; then cp "$ROOT/sh2perl/frontends/go-sh/testdata/$ex" "$tmp/main.go"; else { printf 'package main\nimport "fmt"\nfunc main() {\n'; cat "$ROOT/sh2perl/frontends/go-sh/testdata/$ex"; printf '}\n'; } > "$tmp/main.go"; fi; ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" go run main.go ) < /dev/null 2>/dev/null;;
    py-sh-go) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" python3 "$ROOT/sh2perl/frontends/py-sh-go/testdata/$ex" ) < /dev/null 2>/dev/null;;
    perl-sh-go) ( cd "$tmp" && "$KS" timeout "$TRIAGE_TMO" perl "$ROOT/sh2perl/frontends/perl-sh-go/testdata/$ex" ) < /dev/null 2>/dev/null;;
    *) : ;;
  esac
  rm -rf "$tmp"
}

while read -r fe ex be; do
  [ -n "$fe" ] || continue
  a1=$(fe_emit "$fe" "$ex")
  if [ -z "$a1" ]; then echo "SKIP-EMIT $fe/$ex/$be"; continue; fi
  T=$(mktemp -d "$TRIAGE/.bp.XXXXXX")
  printf '%s' "$a1" > "$T/a1.json"
  # estree reference
  if ! "$CLI" - --target estree < "$T/a1.json" > "$T/e.json" 2>/dev/null; then
    echo "SKIP-ESTREE-REF $fe/$ex/$be (render failed)"; rm -rf "$T"; continue
  fi
  src=""
  if [ "$fe" = "sh2perl" ]; then src="$ROOT/sh2perl/examples/$ex"; elif [ "$fe" = "cpp-sh-go" ]; then src="$ROOT/sh2perl/frontends/cpp-sh-go/testdata_cpp/$ex"; else src="$ROOT/sh2perl/frontends/$fe/testdata/$ex"; fi
  enorm=$("$KS" timeout 30 node "$RUNNER" "$T/e.json" --source "$src" 2>/dev/null | norm)
  if [ "${enorm:0:12}" = "__ESTREE_REF" ]; then
    echo "SKIP-ESTREE-REF $fe/$ex/$be (ref failed)"; rm -rf "$T"; continue
  fi
  nnorm=$(fe_native "$fe" "$ex" | norm)
  # bat has no native — estree IS the oracle
  [ -z "$nnorm" ] && nnorm="$enorm"
  # backend render
  case "$be" in
    js) tgt=js;; perl) tgt=pl;; sh) tgt=sh;;
    c) tgt=c;; go) tgt=go;; python) tgt=py;;
    java) tgt=java;; rust) tgt=rs;; zig) tgt=zig;;
  esac
  if ! "$CLI" - --target "$tgt" < "$T/a1.json" > "$T/rendered" 2>"$T/render.err"; then
    err=$(head -c 120 "$T/render.err")
    echo "FAIL-BACKEND $fe/$ex/$be (render failed: $err)"
  elif head -c 120 "$T/rendered" | grep -qiE "refuse|unsupported"; then
    echo "SKIP-REFUSE $fe/$ex/$be ($(head -c 100 "$T/rendered"))"
  elif [ "$be" = "zig" ]; then
    echo "PASS-RENDER $fe/$ex/$be"
  else
    bnorm=$(be_run "$be" "$T/rendered" "$src" | norm)
    if [ "$bnorm" = "$nnorm" ]; then
      echo "PASS $fe/$ex/$be"
    elif [ "$enorm" = "$nnorm" ]; then
      echo "FAIL-BACKEND $fe/$ex/$be (estree matches native; $be differs)"
      if [ -f "$T/rendered" ]; then echo "  rendered-head: $(head -c 150 "$T/rendered" | tr '\n' '|')"; fi
      echo "  got: $(echo "$bnorm" | head -c 150 | tr '\n' '|')  want: $(echo "$nnorm" | head -c 150 | tr '\n' '|')"
    else
      echo "FAIL-FRONTEND $fe/$ex/$be (estree reference also mismatches)"
    fi
  fi
  rm -rf "$T"
done
