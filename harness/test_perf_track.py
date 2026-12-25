#!/usr/bin/env python3
"""harness/test_perf_track.py — automated checks for perf-track.py.

Exercises the real CLI end to end against a temporary corpus and a fake
transpiler whose transpile/runtime delays are controlled by environment
variables. This keeps the checks deterministic enough for CI while still
running the actual timing, ledger, and comparison code:

  * test_records_transpile_and_runtime
  * test_compare_passes_on_non_regressing_baseline
  * test_compare_fails_on_regression

Set PERF_TRACK_PATH to test another copy of perf-track.py (used to prove the
negative control: a broken comparison must fail this test).
"""

from __future__ import annotations

import csv
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TRACK = Path(os.environ.get("PERF_TRACK_PATH", str(ROOT / "harness" / "perf-track.py")))

COLUMNS = [
    "commit",
    "dirty",
    "timestamp",
    "target",
    "test",
    "transpile_ms",
    "runtime_ms",
    "status",
    "rc",
]


class PerfTrackTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="sh2-perf-test-")
        self.tmp = Path(self._tmp.name)
        self.corpus = self.tmp / "corpus"
        self.corpus.mkdir()
        (self.corpus / "001_demo.sh").write_text("#!/bin/sh\necho ok\n")
        self.fake_cli = self.tmp / "fake-cli"
        self.fake_cli.write_text(
            "#!/bin/sh\n"
            "# perf-track calls: fake-cli --target pl <file>\n"
            'sleep "${FAKE_TRANSPILE_DELAY:-0.001}"\n'
            'printf \'select(undef, undef, undef, %s); print "ok\\\\n";\\n\' '
            '"${FAKE_RUNTIME_DELAY:-0.001}"\n'
        )
        self.fake_cli.chmod(self.fake_cli.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

        self.fast_env = {
            "FAKE_TRANSPILE_DELAY": "0.001",
            "FAKE_RUNTIME_DELAY": "0.03",
        }
        self.slow_env = {
            "FAKE_TRANSPILE_DELAY": "0.3",
            "FAKE_RUNTIME_DELAY": "0.3",
        }

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def run_track(
        self,
        ledger: Path,
        *,
        env: dict[str, str] | None = None,
        compare: str | None = None,
        threshold_pct: float = 200.0,
        threshold_ms: float = 200.0,
    ) -> subprocess.CompletedProcess[str]:
        cmd = [
            sys.executable,
            str(TRACK),
            "--target",
            "pl",
            "--corpus",
            str(self.corpus),
            "--cli",
            str(self.fake_cli),
            "--ledger",
            str(ledger),
            "--threshold-pct",
            str(threshold_pct),
            "--threshold-ms",
            str(threshold_ms),
        ]
        if compare is not None:
            cmd += ["--compare", compare]
        run_env = os.environ.copy()
        for key in ("BASH_ENV", "ENV", "CDPATH"):
            run_env.pop(key, None)
        if env:
            run_env.update(env)
        return subprocess.run(cmd, text=True, capture_output=True, env=run_env)

    def read_rows(self, ledger: Path) -> list[dict[str, str]]:
        with ledger.open(newline="") as fh:
            return list(csv.DictReader(fh, delimiter="\t"))

    def write_baseline_ledger(self, path: Path, source_rows: list[dict[str, str]]) -> None:
        baseline_rows = []
        for row in source_rows:
            baseline = {key: row.get(key, "") for key in COLUMNS}
            baseline["commit"] = "baselinecommit"
            baseline["dirty"] = "0"
            baseline_rows.append(baseline)
        with path.open("w", newline="") as fh:
            writer = csv.DictWriter(fh, fieldnames=COLUMNS, delimiter="\t", lineterminator="\n")
            writer.writeheader()
            writer.writerows(baseline_rows)

    def test_records_transpile_and_runtime(self) -> None:
        ledger = self.tmp / "record.tsv"
        result = self.run_track(ledger, env=self.fast_env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        rows = self.read_rows(ledger)
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertEqual(row["target"], "pl")
        self.assertEqual(row["test"], "001_demo.sh")
        self.assertEqual(row["status"], "ok")
        self.assertGreater(float(row["transpile_ms"]), 0.0)
        self.assertGreater(float(row["runtime_ms"]), 0.0)
        # The fake transpiler and generated program each sleep at least this
        # long, so a broken timing path (zeros/blank) is caught.
        self.assertGreater(float(row["transpile_ms"]), 0.5)
        self.assertGreater(float(row["runtime_ms"]), 0.5)
        # Runtime delay is deliberately much larger than transpile delay, so
        # this also catches an implementation that records one for the other.
        self.assertGreater(
            float(row["runtime_ms"]) - float(row["transpile_ms"]), 10.0
        )

    def _baseline_rows(self) -> list[dict[str, str]]:
        ledger = self.tmp / "baseline-source.tsv"
        result = self.run_track(ledger, env=self.fast_env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return self.read_rows(ledger)

    def test_compare_passes_on_non_regressing_baseline(self) -> None:
        baseline_rows = self._baseline_rows()
        ledger = self.tmp / "clean.tsv"
        self.write_baseline_ledger(ledger, baseline_rows)
        result = self.run_track(
            ledger,
            env=self.fast_env,
            compare="baselinecommit",
            threshold_pct=200.0,
            threshold_ms=200.0,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("REGRESSIONS", result.stdout)
        self.assertIn("no regression", result.stdout.replace("  ", " "))

    def test_compare_fails_on_regression(self) -> None:
        baseline_rows = self._baseline_rows()
        ledger = self.tmp / "regressed.tsv"
        self.write_baseline_ledger(ledger, baseline_rows)
        result = self.run_track(
            ledger,
            env=self.slow_env,
            compare="baselinecommit",
            threshold_pct=200.0,
            threshold_ms=200.0,
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("REGRESSIONS", result.stdout)
        self.assertIn("transpile_ms", result.stdout)
        self.assertIn("runtime_ms", result.stdout)
        rows = self.read_rows(ledger)
        current = [r for r in rows if r["commit"] != "baselinecommit"]
        self.assertEqual(len(current), 1)
        self.assertEqual(current[0]["status"], "ok")
        self.assertGreater(float(current[0]["transpile_ms"]), 20.0)
        self.assertGreater(float(current[0]["runtime_ms"]), 20.0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
