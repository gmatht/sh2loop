#!/usr/bin/env python3
"""harness/perf-track.py — per-test transpile/runtime timing history.

WHY THIS EXISTS. The correctness gates answer "does it match bash?"; they
do not answer "did this commit make the translator or emitted program much
slower?" This tool records, for every corpus example, how long the transpile
takes and how long the emitted program runs. Rows are keyed by git commit and
core/appended to a TSV ledger so a later commit can be compared against an
earlier one test by test.

Usage:
  harness/perf-track.py [options] [prefix]

  Default action: measure every selected example, append rows to the ledger
  (one row per test), and print a summary. With --compare REF, also compare
  the new measurements against an earlier commit in the ledger and exit 1 if
  a transpile or runtime regression exceeds the thresholds.

  REF can be:
    prev     the previous distinct commit in the ledger (not the current one)
    latest   the last recorded commit in the ledger other than the current one
    <rev>    an explicit ledger commit id or unambiguous prefix

Targets:
  estree (default, production path), pl (Perl), py (Python), rs (Rust).

Environment:
  OTRANSPILERL_BIN / CLI   CLI path (default otranspilerl/target/debug/otranspilerl-cli)
  PERF_CORPUS              corpus dir (default sh2perl/examples)
  PERF_LEDGER              ledger path (default harness/perf-history.tsv)

The emitted program runs in the same hermetic environment as the equivalence
gates (harness/hermetic-env.sh): minimal PATH and a fixed C.UTF-8 locale.
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import os
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CLI = ROOT / "otranspilerl" / "target" / "debug" / "otranspilerl-cli"
DEFAULT_CORPUS = ROOT / "sh2perl" / "examples"
DEFAULT_LEDGER = ROOT / "harness" / "perf-history.tsv"

# Keep these defaults in sync with harness/hermetic-env.sh.
HERMETIC_PATH = os.environ.get("SH2_HERMETIC_PATH", "/usr/local/bin:/usr/bin:/bin")
HERMETIC_LOCALE = os.environ.get("SH2_HERMETIC_LOCALE", "C.UTF-8")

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


def hermetic_env(extra: dict[str, str] | None = None) -> dict[str, str]:
    env = os.environ.copy()
    for key in ("BASH_ENV", "ENV", "CDPATH"):
        env.pop(key, None)
    env["PATH"] = HERMETIC_PATH
    env["LC_ALL"] = HERMETIC_LOCALE
    env["LANG"] = HERMETIC_LOCALE
    env["LANGUAGE"] = HERMETIC_LOCALE
    if extra:
        env.update(extra)
    return env


def which(name: str) -> str:
    found = shutil.which(name)
    if not found:
        die(f"required command not found on PATH: {name}")
    return found


def die(message: str) -> None:
    print(f"perf-track: {message}", file=sys.stderr)
    sys.exit(2)


def git_info() -> tuple[str, str]:
    try:
        commit = subprocess.check_output(
            ["git", "-C", str(ROOT), "rev-parse", "--short=12", "HEAD"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        dirty = subprocess.check_output(
            ["git", "-C", str(ROOT), "status", "--porcelain", "--untracked-files=no"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        return commit or "unknown", "1" if dirty else "0"
    except (OSError, subprocess.CalledProcessError):
        return "unknown", "0"


def ensure_ledger(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.stat().st_size == 0:
        with path.open("w", newline="") as fh:
            writer = csv.DictWriter(fh, fieldnames=COLUMNS, delimiter="\t", lineterminator="\n")
            writer.writeheader()


def append_rows(path: Path, rows: list[dict[str, str]]) -> None:
    ensure_ledger(path)
    with path.open("a", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=COLUMNS, delimiter="\t", lineterminator="\n")
        writer.writerows(rows)


def load_rows(path: Path) -> list[dict[str, str]]:
    if not path.exists() or path.stat().st_size == 0:
        return []
    rows = []
    with path.open("r", newline="") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            if row.get("test"):
                rows.append({key: (row.get(key) or "") for key in COLUMNS})
    return rows


def run_timed(
    argv: list[str],
    *,
    env: dict[str, str],
    timeout: float,
    cwd: Path | None = None,
    stdout=None,
    executable: str | None = None,
    new_session: bool = False,
) -> tuple[float | None, int | None, str | None]:
    """Run argv, return (elapsed_ms, returncode, failure_kind).

    failure_kind is None on normal exit (any returncode), or "timeout" /
    "spawn-error". A timed-out child is killed as a process group so an
    example that forks a writer cannot outlive the measurement.
    """
    t0 = time.perf_counter_ns()
    try:
        proc = subprocess.Popen(
            argv,
            cwd=str(cwd) if cwd else None,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=stdout if stdout is not None else subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            executable=executable,
            start_new_session=new_session,
        )
    except OSError:
        return None, None, "spawn-error"

    timed_out = False
    rc: int | None = None
    try:
        rc = proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            try:
                proc.kill()
            except ProcessLookupError:
                pass
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            pass
    finally:
        if new_session:
            # Best-effort session cleanup for descendants that outlived the
            # leader (the same leak class handled by harness/kill-session.sh).
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass

    elapsed_ms = (time.perf_counter_ns() - t0) / 1_000_000.0
    if timed_out:
        return elapsed_ms, None, "timeout"
    return elapsed_ms, rc, None


def median(values: list[float]) -> float:
    return statistics.median(values)


def format_ms(value: float | None) -> str:
    return "" if value is None else f"{value:.3f}"


def collect_tests(corpus: Path, prefix: str, limit: int) -> list[Path]:
    tests = sorted(corpus.glob("*.sh"), key=lambda p: p.name)
    if prefix:
        tests = [p for p in tests if prefix in p.name]
    if limit > 0:
        tests = tests[:limit]
    return tests


def make_row(
    commit: str,
    dirty: str,
    timestamp: str,
    target: str,
    test: str,
    transpile_ms: float | None,
    runtime_ms: float | None,
    status: str,
    rc: int | str | None,
) -> dict[str, str]:
    return {
        "commit": commit,
        "dirty": dirty,
        "timestamp": timestamp,
        "target": target,
        "test": test,
        "transpile_ms": format_ms(transpile_ms),
        "runtime_ms": format_ms(runtime_ms),
        "status": status,
        "rc": "" if rc is None else str(rc),
    }


def measure_test(
    test: Path,
    *,
    target: str,
    cli: str,
    timeout: float,
    repeat: int,
    tool_paths: dict[str, str],
    commit: str,
    dirty: str,
    timestamp: str,
) -> dict[str, str]:
    name = test.name

    # Mirror the equivalence gates: bash -n failures are not executed.
    try:
        syntax = subprocess.run(
            ["bash", "-n", str(test)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=min(timeout, 20.0),
        )
        if syntax.returncode != 0:
            return make_row(commit, dirty, timestamp, target, name, None, None, "skip-bashn", None)
    except (OSError, subprocess.TimeoutExpired):
        pass

    host_env = os.environ.copy()
    run_env = hermetic_env()

    with tempfile.TemporaryDirectory(prefix="sh2-perf-") as tmp_s:
        tmp = Path(tmp_s)
        art = tmp / "art"
        cwd = tmp / "cwd"
        art.mkdir()
        cwd.mkdir()
        shutil.copyfile(test, cwd / "prog.sh")

        if target == "estree":
            out_path = art / "prog.estree.json"
        elif target == "pl":
            out_path = art / "prog.pl"
        elif target == "py":
            out_path = art / "prog.py"
        else:  # rs
            out_path = art / "prog.rs"

        transpile_times: list[float] = []
        emit_rc: int | None = None
        emit_failure: str | None = None
        for _ in range(max(1, repeat)):
            with out_path.open("wb") as out_fh:
                ms, rc, failure = run_timed(
                    [cli, "--target", target, str(test)],
                    env=host_env,
                    timeout=timeout,
                    stdout=out_fh,
                )
            if failure is not None:
                emit_failure = f"emit-{failure}"
                if ms is not None:
                    transpile_times.append(ms)
                break
            emit_rc = rc
            if ms is not None:
                transpile_times.append(ms)
            if rc != 0 or not out_path.exists() or out_path.stat().st_size == 0:
                emit_failure = "emit-fail"
                break

        transpile_ms = median(transpile_times) if transpile_times else None
        if emit_failure is not None:
            return make_row(
                commit, dirty, timestamp, target, name,
                transpile_ms, None, emit_failure, emit_rc,
            )

        runtime_cmd: list[str]
        runtime_cwd = cwd
        runtime_extra_env: dict[str, str] = {}
        runtime_executable: str | None = None
        runtime_argv0: str | None = None

        if target == "estree":
            runtime_cmd = [
                tool_paths["node"],
                str(ROOT / "harness" / "estree-runner.mjs"),
                str(out_path),
                "--source",
                str(test),
            ]
        elif target == "pl":
            runtime_cmd = [
                tool_paths["perl"],
                "-M5.010",
                "-e",
                "$0 = shift @ARGV; my $__f = shift @ARGV; do $__f",
                str(test),
                str(out_path),
            ]
        elif target == "py":
            runtime_cmd = [tool_paths["python3"], str(out_path)]
            runtime_extra_env["SH2_ARGV0"] = "prog.sh"
        else:  # rs: compile once outside the runtime measurement
            compile_cmd: list[str]
            binary = art / "prog.bin"
            src_text = out_path.read_text(errors="replace") if out_path.exists() else ""
            if "regex::Regex" in src_text or "revera::" in src_text:
                proj = art / "proj"
                gen = subprocess.run(
                    [cli, "--target", "rs", "--cargo-dir", str(proj), str(test)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    env=host_env,
                    timeout=max(timeout, 60.0),
                )
                if gen.returncode != 0:
                    return make_row(
                        commit, dirty, timestamp, target, name,
                        transpile_ms, None, "compile-generate-fail", None,
                    )
                build = subprocess.run(
                    ["cargo", "build", "--offline", "--release", "--quiet"],
                    cwd=str(proj),
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    env=host_env,
                    timeout=max(timeout, 180.0),
                )
                binary = proj / "target" / "release" / "sh2prog"
                if build.returncode != 0 or not binary.exists():
                    return make_row(
                        commit, dirty, timestamp, target, name,
                        transpile_ms, None, "compile-fail", build.returncode,
                    )
            else:
                compile_cmd = [
                    tool_paths["rustc"],
                    "--crate-name",
                    "prog",
                    str(out_path),
                    "-o",
                    str(binary),
                ]
                build = subprocess.run(
                    compile_cmd,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    env=host_env,
                    timeout=max(timeout, 120.0),
                )
                if build.returncode != 0 or not binary.exists():
                    return make_row(
                        commit, dirty, timestamp, target, name,
                        transpile_ms, None, "compile-fail", build.returncode,
                    )
            # argv[0] must be prog.sh, as in harness/fail-rs.
            runtime_cmd = ["prog.sh"]
            runtime_executable = str(binary)

        runtime_times: list[float] = []
        runtime_rc: int | None = None
        runtime_failure: str | None = None
        for _ in range(max(1, repeat)):
            env = dict(run_env)
            env.update(runtime_extra_env)
            ms, rc, failure = run_timed(
                runtime_cmd,
                env=env,
                timeout=timeout,
                cwd=runtime_cwd,
                executable=runtime_executable,
                new_session=True,
            )
            if failure is not None:
                runtime_failure = f"runtime-{failure}"
                if ms is not None:
                    runtime_times.append(ms)
                break
            runtime_rc = rc
            if ms is not None:
                runtime_times.append(ms)

        runtime_ms = median(runtime_times) if runtime_times else None
        if runtime_failure is not None:
            status = runtime_failure
        else:
            status = "ok"
        return make_row(
            commit, dirty, timestamp, target, name,
            transpile_ms, runtime_ms, status, runtime_rc,
        )


def latest_ok_by_test(rows: list[dict[str, str]], target: str, commit: str) -> dict[str, dict[str, str]]:
    selected: dict[str, dict[str, str]] = {}
    for row in rows:
        if row["target"] != target or row["commit"] != commit:
            continue
        if row["status"] != "ok":
            continue
        selected[row["test"]] = row
    return selected


def pick_reference_commit(
    rows: list[dict[str, str]],
    target: str,
    current_commit: str,
    ref: str,
) -> str | None:
    target_rows = [r for r in rows if r["target"] == target]
    if not target_rows:
        return None
    if ref in ("prev", "latest"):
        # Order commits by their most recent occurrence in the ledger.
        order: list[str] = []
        for row in target_rows:
            c = row["commit"]
            if c in order:
                order.remove(c)
            order.append(c)
        candidates = [c for c in order if c != current_commit]
        if not candidates:
            return None
        return candidates[-1]
    matches: list[str] = []
    for row in target_rows:
        c = row["commit"]
        if (c == ref or c.startswith(ref)) and c not in matches:
            matches.append(c)
    if not matches:
        return None
    return matches[-1]


def compare_runs(
    new_rows: list[dict[str, str]],
    ledger_rows: list[dict[str, str]],
    *,
    target: str,
    current_commit: str,
    ref: str,
    threshold_pct: float,
    threshold_ms: float,
) -> int:
    ref_commit = pick_reference_commit(ledger_rows, target, current_commit, ref)
    if ref_commit is None:
        print(f"Compare: no reference commit found for {ref!r} (target {target}).")
        return 0
    baseline = latest_ok_by_test(ledger_rows, target, ref_commit)
    current = {r["test"]: r for r in new_rows if r["status"] == "ok"}
    print(f"Compare: {current_commit} vs {ref_commit} (target {target})")
    if not baseline:
        print(f"  reference commit {ref_commit} has no successful measurements.")
        return 0

    regressions: list[tuple[str, str, float, float, float, float]] = []
    compared = 0
    for test in sorted(current):
        old = baseline.get(test)
        if old is None:
            continue
        new = current[test]
        compared += 1
        for metric in ("transpile_ms", "runtime_ms"):
            old_s = old.get(metric, "")
            new_s = new.get(metric, "")
            if not old_s or not new_s:
                continue
            old_v = float(old_s)
            new_v = float(new_s)
            delta = new_v - old_v
            if old_v > 0:
                pct = (delta / old_v) * 100.0
            else:
                pct = 0.0 if new_v == 0 else float("inf")
            if delta > threshold_ms and pct > threshold_pct:
                regressions.append((test, metric, old_v, new_v, delta, pct))

    print(f"  compared {compared} test(s) against {len(baseline)} baseline row(s)")
    if not regressions:
        print(f"  no regression over +{threshold_pct:g}% and +{threshold_ms:g} ms")
        return 0
    print(
        f"  REGRESSIONS over +{threshold_pct:g}% and +{threshold_ms:g} ms: "
        f"{len(regressions)}"
    )
    for test, metric, old_v, new_v, delta, pct in sorted(regressions, key=lambda r: (-r[5], -r[4])):
        pct_s = "inf" if pct == float("inf") else f"{pct:+.1f}%"
        print(f"    {test}  {metric}: {old_v:.3f} -> {new_v:.3f} ms ({delta:+.3f} ms, {pct_s})")
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Record per-test transpile/runtime timings by git commit, and compare commits.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""examples:
  harness/perf-track.py --limit 20
  harness/perf-track.py --target pl --compare prev
  harness/perf-track.py --target estree --limit 10 --compare <commit>
  PERF_LEDGER=/tmp/perf.tsv harness/perf-track.py 070
""",
    )
    parser.add_argument("prefix", nargs="?", default="", help="only tests whose filename contains prefix")
    parser.add_argument("--target", choices=["estree", "pl", "py", "rs"], default="estree",
                        help="target to measure (default: estree, the production path)")
    parser.add_argument("--ledger", default=os.environ.get("PERF_LEDGER", str(DEFAULT_LEDGER)),
                        help="TSV history ledger (default: %(default)s)")
    parser.add_argument("--corpus", default=os.environ.get("PERF_CORPUS", str(DEFAULT_CORPUS)),
                        help="corpus directory (default: %(default)s)")
    parser.add_argument("--cli", default=os.environ.get("OTRANSPILERL_BIN")
                        or os.environ.get("CLI") or str(DEFAULT_CLI),
                        help="otranspilerl-cli path (default: %(default)s)")
    parser.add_argument("--limit", type=int, default=0, help="limit number of tests (0 = all)")
    parser.add_argument("--timeout", type=float, default=20.0,
                        help="per-phase timeout in seconds (default: %(default)s)")
    parser.add_argument("--repeat", type=int, default=1,
                        help="median of N invocations per test (default: %(default)s)")
    parser.add_argument("--compare", nargs="?", const="prev", default=None, metavar="REF",
                        help="compare against a ledger commit: prev, latest, or a commit id/prefix")
    parser.add_argument("--threshold-pct", type=float, default=25.0,
                        help="regression percent threshold (default: %(default)s)")
    parser.add_argument("--threshold-ms", type=float, default=2.0,
                        help="minimum absolute regression in ms (default: %(default)s)")
    args = parser.parse_args(argv)

    cli = str(Path(args.cli).resolve())
    if not os.access(cli, os.X_OK):
        die(f"CLI missing or not executable: {cli} (build otranspilerl-cli first)")
    corpus = Path(args.corpus)
    if not corpus.is_dir():
        die(f"corpus directory missing: {corpus}")
    ledger = Path(args.ledger)
    tests = collect_tests(corpus, args.prefix, args.limit)
    if not tests:
        die(f"no corpus tests match prefix {args.prefix!r} in {corpus}")

    tool_paths: dict[str, str] = {}
    if args.target == "estree":
        tool_paths["node"] = which("node")
    elif args.target == "pl":
        tool_paths["perl"] = which("perl")
    elif args.target == "py":
        tool_paths["python3"] = which("python3")
    elif args.target == "rs":
        tool_paths["rustc"] = which("rustc")
        tool_paths["cargo"] = which("cargo")

    commit, dirty = git_info()
    timestamp = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(f"perf-track: {len(tests)} test(s), target={args.target}, commit={commit}"
          + (" (dirty)" if dirty == "1" else ""))

    new_rows: list[dict[str, str]] = []
    for idx, test in enumerate(tests, 1):
        row = measure_test(
            test,
            target=args.target,
            cli=cli,
            timeout=args.timeout,
            repeat=args.repeat,
            tool_paths=tool_paths,
            commit=commit,
            dirty=dirty,
            timestamp=timestamp,
        )
        new_rows.append(row)
        if idx == 1 or idx == len(tests) or idx % 50 == 0:
            print(f"  [{idx}/{len(tests)}] {test.name}: status={row['status']}"
                  f" transpile={row['transpile_ms'] or '-'}ms runtime={row['runtime_ms'] or '-'}ms")

    append_rows(ledger, new_rows)

    ok_rows = [r for r in new_rows if r["status"] == "ok"]
    statuses: dict[str, int] = {}
    for row in new_rows:
        statuses[row["status"]] = statuses.get(row["status"], 0) + 1
    status_s = ", ".join(f"{k}={v}" for k, v in sorted(statuses.items()))
    t_vals = [float(r["transpile_ms"]) for r in ok_rows if r["transpile_ms"]]
    r_vals = [float(r["runtime_ms"]) for r in ok_rows if r["runtime_ms"]]
    print(f"Recorded {len(new_rows)} row(s) in {ledger}")
    print(f"  status: {status_s}")
    if t_vals:
        print(f"  transpile median: {median(t_vals):.3f} ms (sum {sum(t_vals):.1f} ms)")
    if r_vals:
        print(f"  runtime median:   {median(r_vals):.3f} ms (sum {sum(r_vals):.1f} ms)")

    if args.compare is not None:
        # Load after append so the new rows are in the ledger; pick_reference_commit
        # excludes the current commit for prev/latest and explicit refs are user-chosen.
        ledger_rows = load_rows(ledger)
        return compare_runs(
            new_rows,
            ledger_rows,
            target=args.target,
            current_commit=commit,
            ref=args.compare,
            threshold_pct=args.threshold_pct,
            threshold_ms=args.threshold_ms,
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
