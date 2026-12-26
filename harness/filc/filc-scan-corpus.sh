#!/usr/bin/env bash
# filc-scan-corpus — run the cpp-sh-go Fil-C scanner parity corpus.
#
# The corpus lives in sh2perl/frontends/cpp-sh-go/testdata_filc/.  The Go
# test TestFilcScanParityCorpus scans every case file, compares the rows
# with expected.tsv, and checks the strict syntax-error refusal.
#
# Usage:
#   harness/filc/filc-scan-corpus.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FE="$ROOT/sh2perl/frontends/cpp-sh-go"
[ -d "$FE" ] || { echo "filc-scan-corpus: frontend not found: $FE" >&2; exit 4; }

cd "$FE"
go test -count=1 -run '^TestFilcScanParityCorpus$' .
