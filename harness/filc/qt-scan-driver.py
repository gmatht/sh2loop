#!/usr/bin/env python3
"""Reproducible targeted Fil-C scanner driver for the Qt port.

This driver reproduces the targeted per-file preprocessed scan described in
harness/filc/filc-scan-report.md.  It reads per-file compile flags from a
build.ninja (the same way harness/filc/qt-emit-driver.py does), then runs the
cpp-sh-go Fil-C scanner on each file with:

    cpp-sh-go --filc-scan --preprocess --scan-tolerant \
        --compiler <fil++> --cpp-flag=<flags...> <absolute-file>

Compile flags come from the matching CXX/C compile edge in build.ninja:
DEFINES, INCLUDES, and the -D/-std= part of FLAGS.  PCH flags (-Xclang pairs,
-Winvalid-pch) and codegen/warning flags are dropped.

Sources are matched to build.ninja edges by their path relative to --root, so
a stock Qt tree can reuse the live tree's flags (the build.ninja source paths
point at the configured tree, but the relative path is the same).  Headers and
other files without their own compile edge use: a compile edge in the same
directory; else a source in the same module that includes the file; else the
nearest ancestor directory with a compile edge.

Output paths: scanner rows are printed with paths relative to --root by
default (for example src/corelib/kernel/qproperty.cpp), so live and stock
scans compare directly.  Pass --absolute to keep the scanner's absolute paths.

Default output: TSV rows (file<TAB>line<TAB>kind<TAB>detail) go to --out
(default "-", stdout).  A progress/summary report goes to stderr, and optional
JSON counts go to --summary-json.

The driver never writes under the Qt root; it writes only --out and
--summary-json when given.

Default file list (no --files / --patches): the 50 targeted files from
filc-scan-report.md -- the 44 src/ C/C++ files touched by patches 0001-0008
plus the 6 scanner-audit extras (qsemaphore.h, qmutex.h, qmutex.cpp,
qcontiguouscache.h, qcontiguouscache.cpp, qxcbnativeinterface.cpp).

Examples:
  harness/filc/qt-scan-driver.py \
      --root /home/john/src/qt-filc/qtbase \
      --build-dir /home/john/src/qt-filc/build \
      --scanner /tmp/cpp-sh-go-scan \
      --out /tmp/qt-scan-live.tsv --summary-json /tmp/qt-scan-live.json

  harness/filc/qt-scan-driver.py --root /home/john/src/qt32/stock-qt \
      --files src/corelib/kernel/qproperty.cpp src/corelib/kernel/qobject_p_p.h
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time
from collections import Counter

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_PATCHES_DIR = os.path.join(SCRIPT_DIR, "patches")
DEFAULT_COMPILER = "/home/john/filc-0.687-linux-x86_64/build/bin/fil++"
C_CPP_EXTS = (
    ".c", ".cc", ".cpp", ".cxx",
    ".h", ".hh", ".hpp", ".hxx",
    ".inl", ".m", ".mm",
)
SRC_EXTS = (".c", ".cc", ".cpp", ".cxx")
CXX_SRC_EXTS = (".cc", ".cpp", ".cxx")
# Extra files from scanner-audit.md not touched by the patch series.
EXTRA_TARGETS = [
    "src/corelib/thread/qsemaphore.h",
    "src/corelib/thread/qmutex.h",
    "src/corelib/thread/qmutex.cpp",
    "src/corelib/tools/qcontiguouscache.h",
    "src/corelib/tools/qcontiguouscache.cpp",
    "src/plugins/platforms/xcb/qxcbnativeinterface.cpp",
]
BUILD_EDGE_RE = re.compile(r"^build (\S+): (\S+) (\S+)")
VAR_RE = re.compile(r"^  ([A-Za-z0-9_]+) = (.*)$")
PATCH_PATH_RE = re.compile(r"^(?:\+\+\+|---) [ab]/(.+?)\s*$")


def parse_ninja(path: str):
    """Return compiler edges as dicts with out/rule/src/bindings."""
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    text = re.sub(r"\\\n", " ", text)
    lines = text.split("\n")
    edges = []
    i = 0
    while i < len(lines):
        m = BUILD_EDGE_RE.match(lines[i])
        if not m:
            i += 1
            continue
        out, rule, src = m.group(1), m.group(2), m.group(3)
        bindings: dict[str, str] = {}
        j = i + 1
        while j < len(lines):
            ln = lines[j]
            if ln == "" or ln.startswith("  "):
                vm = VAR_RE.match(ln)
                if vm:
                    bindings[vm.group(1)] = vm.group(2)
                j += 1
                continue
            break
        if rule.startswith(("CXX_COMPILER", "C_COMPILER")):
            edges.append({
                "out": out,
                "rule": rule,
                "src": src,
                "bindings": bindings,
            })
        i = j
    return edges


def flags_for_bindings(bindings: dict[str, str]) -> list[str]:
    flags: list[str] = []
    for key in ("DEFINES", "INCLUDES"):
        val = bindings.get(key, "")
        if val:
            flags.extend(shlex.split(val))
    raw = bindings.get("FLAGS", "")
    if raw:
        toks = shlex.split(raw)
        skip_next = False
        for tok in toks:
            if skip_next:
                skip_next = False
                continue
            if tok == "-Xclang":
                # PCH flags: -Xclang -include-pch -Xclang <pch> ...
                skip_next = True
                continue
            if tok == "-Winvalid-pch":
                continue
            if tok.startswith("-std=") or tok.startswith("-D"):
                flags.append(tok)
    # Deduplicate while keeping order (DEFINES and FLAGS can overlap).
    seen = set()
    out = []
    for fl in flags:
        if fl not in seen:
            seen.add(fl)
            out.append(fl)
    return out


def read_patch_paths(patches_dir: str) -> list[str]:
    """Return sorted rel paths from unified diff headers in the patch series."""
    if not os.path.isdir(patches_dir):
        return []
    found = set()
    for name in sorted(os.listdir(patches_dir)):
        if not name.endswith(".patch"):
            continue
        with open(os.path.join(patches_dir, name), "r",
                  encoding="utf-8", errors="replace") as f:
            for line in f:
                m = PATCH_PATH_RE.match(line.rstrip("\n"))
                if m:
                    p = m.group(1).lstrip("./")
                    if p and p != "/dev/null":
                        found.add(p)
    return sorted(found)


def default_targets(patches_dir: str) -> list[str]:
    targets = [
        p for p in read_patch_paths(patches_dir)
        if p.startswith("src/") and p.endswith(C_CPP_EXTS)
    ]
    for extra in EXTRA_TARGETS:
        if extra not in targets:
            targets.append(extra)
    return sorted(set(targets))


class EdgeIndex:
    """Compile-edge flag lookup keyed by path relative to the Qt root."""

    def __init__(self, edges: list[dict], build_dir: str):
        self.build_dir = build_dir
        self.edges = []
        for e in edges:
            src = e["src"]
            if not os.path.isabs(src):
                src = os.path.normpath(os.path.join(build_dir, src))
            else:
                src = os.path.normpath(src)
            self.edges.append({
                "src": src,
                "flags": flags_for_bindings(e["bindings"]),
            })
        self.edges.sort(key=lambda e: e["src"])
        self._src_text: dict[str, str] = {}

    def flags_for(self, rel: str) -> tuple[list[str] | None, str]:
        """Return (flags, how) for rel; how names the resolution method."""
        rel = rel.replace(os.sep, "/")
        exact = [e for e in self.edges if e["src"].endswith("/" + rel)]
        if exact:
            return exact[0]["flags"], "exact"
        d = os.path.dirname(rel)
        if d:
            marker = "/" + d + "/"
            same_dir = [
                e for e in self.edges
                if marker in e["src"] and e["src"].endswith(SRC_EXTS)
            ]
            if same_dir:
                cxx = [e for e in same_dir if e["src"].endswith(CXX_SRC_EXTS)]
                pick = (cxx or same_dir)[0]
                return pick["flags"], "same-dir"
        # Same module source that includes this file (header fallback).
        base = os.path.basename(rel)
        if base and rel.endswith((".h", ".hh", ".hpp", ".hxx", ".inl")):
            parts = rel.split("/")
            module = "/".join(parts[:2]) + "/" if len(parts) >= 3 else d + "/"
            pat = re.compile(r'["<]' + re.escape(base) + r'[">]')
            for e in self.edges:
                if "/" + module not in e["src"]:
                    continue
                if not e["src"].endswith(SRC_EXTS):
                    continue
                text = self._read_cached(e["src"])
                if pat.search(text):
                    return e["flags"], "include-ref"
        # Nearest ancestor directory that has a compile edge.
        ad = d
        while ad and ad not in (".", "/"):
            marker = "/" + ad + "/"
            cand = [e for e in self.edges if marker in e["src"]]
            if cand:
                return cand[0]["flags"], "ancestor-dir"
            ad = os.path.dirname(ad)
        return None, "none"

    def _read_cached(self, path: str) -> str:
        if path not in self._src_text:
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    self._src_text[path] = f.read()
            except OSError:
                self._src_text[path] = ""
        return self._src_text[path]


def run_cmd(cmd: list[str], timeout: int):
    """Run cmd with a timeout; kill the whole process group on timeout."""
    t0 = time.time()
    try:
        p = subprocess.Popen(
            cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, start_new_session=True)
    except OSError as exc:
        return -1, "", str(exc), time.time() - t0, False
    try:
        out, err = p.communicate(timeout=timeout)
        return p.returncode, out, err, time.time() - t0, False
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            try:
                p.kill()
            except OSError:
                pass
        try:
            out, err = p.communicate(timeout=5)
        except Exception:
            out, err = "", f"timeout after {timeout}s"
        return -1, out or "", err or f"timeout after {timeout}s", \
            time.time() - t0, True


def normalize_error(msg: str) -> str:
    text = (msg or "").strip()
    first = ""
    for ln in text.splitlines():
        if ln.strip():
            first = ln.strip()
            break
    first = re.sub(r"^filc-scan:\s*", "", first)
    if ": preprocess failed" in first:
        first = first.split(": preprocess failed", 1)[1]
        first = "preprocess failed" + first
    first = re.sub(r"^[^:\s]+:\d+(?::\d+)?: ", "", first)
    return first[:240] if first else "scan failed"


def normalize_row(line: str, root: str, absolute: bool) -> str | None:
    """Relativize the file field of a TSV row; return None for non-rows."""
    line = line.rstrip("\r\n")
    if not line:
        return None
    parts = line.split("\t")
    if len(parts) < 4:
        return None
    f = parts[0]
    if not absolute:
        ap = os.path.abspath(f)
        if ap == root or ap.startswith(root + os.sep):
            f = os.path.relpath(ap, root).replace(os.sep, "/")
        else:
            f = f.replace(os.sep, "/")
    parts[0] = f
    return "\t".join(parts)


def process_one(rel: str, root: str, index: EdgeIndex, scanner: str,
                compiler: str, timeout: int, absolute: bool):
    abs_path = os.path.join(root, rel)
    res = {
        "rel": rel,
        "error": "",
        "rows": [],
        "flags_how": "",
        "seconds": 0.0,
    }
    if not os.path.exists(abs_path):
        res["error"] = "file not found under root"
        return res
    flags, how = index.flags_for(rel)
    res["flags_how"] = how
    if flags is None:
        res["error"] = "no matching compile flags in build.ninja"
        return res
    cmd = [
        scanner, "--filc-scan", "--preprocess", "--scan-tolerant",
        "--compiler", compiler,
    ]
    for fl in flags:
        cmd.append("--cpp-flag=" + fl)
    cmd.append(abs_path)
    rc, out, err, secs, timed_out = run_cmd(cmd, timeout)
    res["seconds"] = secs
    if timed_out:
        res["error"] = f"timeout after {timeout}s"
        return res
    rows = []
    for line in out.splitlines():
        row = normalize_row(line, root, absolute)
        if row:
            rows.append(row)
    res["rows"] = rows
    if rc != 0:
        res["error"] = normalize_error(err)
    return res


def parse_requested_files(args, patches_dir: str) -> tuple[list[str], str]:
    """Return (sorted unique rel paths, source label)."""
    raw: list[str] = []
    label = "default"
    if args.files:
        label = "files"
        for group in args.files:
            for tok in group:
                if tok.endswith(C_CPP_EXTS) or not os.path.isfile(tok):
                    raw.append(tok)
                else:
                    with open(tok, "r", encoding="utf-8", errors="replace") as f:
                        for ln in f:
                            ln = ln.strip()
                            if ln and not ln.startswith("#"):
                                raw.append(ln)
    elif args.patches:
        label = "patches"
        raw = [p for p in read_patch_paths(patches_dir)
               if p.endswith(C_CPP_EXTS)]
    else:
        raw = default_targets(patches_dir)
    root = os.path.abspath(args.root)
    out = set()
    for p in raw:
        p = p.strip()
        if not p:
            continue
        if os.path.isabs(p):
            ap = os.path.abspath(p)
            if ap.startswith(root + os.sep):
                p = os.path.relpath(ap, root)
            else:
                print(f"qt-scan-driver: skipping path outside root: {p}",
                      file=sys.stderr)
                continue
        p = os.path.normpath(p).replace(os.sep, "/")
        if p.startswith("../"):
            print(f"qt-scan-driver: skipping path outside root: {p}",
                  file=sys.stderr)
            continue
        out.add(p)
    return sorted(out), label


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default="/home/john/src/qt-filc/qtbase",
                    help="Qt source root (read-only)")
    ap.add_argument("--build-dir", default="/home/john/src/qt-filc/build",
                    help="build directory that contains build.ninja")
    ap.add_argument("--build-ninja", default="",
                    help="override path to build.ninja")
    ap.add_argument("--scanner", default="/tmp/cpp-sh-go-scan",
                    help="path to built cpp-sh-go CLI")
    ap.add_argument("--compiler", default=DEFAULT_COMPILER,
                    help="preprocessor compiler (fil++)")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--timeout", type=int, default=60,
                    help="per-file scanner timeout in seconds")
    ap.add_argument("--files", action="append", nargs="+", metavar="PATH",
                    help="explicit files, or a list file (one path per line); "
                         "may be repeated")
    ap.add_argument("--patches", action="store_true",
                    help="use C/C++ paths touched by patches/*.patch")
    ap.add_argument("--patches-dir", default=DEFAULT_PATCHES_DIR)
    ap.add_argument("--out", default="-",
                    help="TSV output path ('-' = stdout)")
    ap.add_argument("--summary-json", default="",
                    help="write JSON summary to this path")
    ap.add_argument("--absolute", action="store_true",
                    help="keep absolute paths in TSV rows")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    build_ninja = args.build_ninja or os.path.join(args.build_dir,
                                                   "build.ninja")
    if not os.path.isdir(root):
        print(f"qt-scan-driver: root not found: {root}", file=sys.stderr)
        return 2
    if not os.path.isfile(build_ninja):
        print(f"qt-scan-driver: build.ninja not found: {build_ninja}",
              file=sys.stderr)
        return 2
    if not os.path.isfile(args.scanner) or not os.access(args.scanner,
                                                         os.X_OK):
        print(f"qt-scan-driver: scanner not executable: {args.scanner}",
              file=sys.stderr)
        return 2

    requested, file_source = parse_requested_files(args, args.patches_dir)
    edges = parse_ninja(build_ninja)
    index = EdgeIndex(edges, os.path.abspath(args.build_dir))

    t0 = time.time()
    results = []
    with concurrent.futures.ThreadPoolExecutor(
            max_workers=max(1, args.jobs)) as ex:
        futs = {
            ex.submit(process_one, rel, root, index, args.scanner,
                      args.compiler, args.timeout, args.absolute): rel
            for rel in requested
        }
        done = 0
        for fut in concurrent.futures.as_completed(futs):
            rel = futs[fut]
            try:
                res = fut.result()
            except Exception as exc:  # pragma: no cover - defensive
                res = {"rel": rel, "error": f"driver error: {exc}",
                       "rows": [], "flags_how": "", "seconds": 0.0}
            results.append(res)
            done += 1
            if done % 10 == 0 or done == len(requested):
                print(f"  {done}/{len(requested)} files "
                      f"({time.time() - t0:.1f}s)", file=sys.stderr)

    elapsed = time.time() - t0
    results.sort(key=lambda r: r["rel"])
    rows = []
    for r in results:
        rows.extend(r["rows"])

    def row_key(row: str):
        parts = row.split("\t")
        try:
            line_no = int(parts[1])
        except (IndexError, ValueError):
            line_no = 0
        kind = parts[2] if len(parts) > 2 else ""
        detail = parts[3] if len(parts) > 3 else ""
        return (parts[0], line_no, kind, detail)

    rows.sort(key=row_key)
    kind_counts = Counter(
        (row.split("\t")[2] if len(row.split("\t")) > 2 else "")
        for row in rows)
    failed = [r for r in results if r["error"]]
    scanned = len(results) - len(failed)

    out_text = "".join(row + "\n" for row in rows)
    if args.out == "-":
        sys.stdout.write(out_text)
    else:
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(out_text)

    summary = {
        "root": root,
        "build_ninja": build_ninja,
        "scanner": args.scanner,
        "compiler": args.compiler,
        "jobs": args.jobs,
        "timeout": args.timeout,
        "file_source": file_source,
        "requested_files": len(requested),
        "scanned_files": scanned,
        "failed_files": len(failed),
        "rows": len(rows),
        "counts_by_kind": dict(sorted(kind_counts.items())),
        "elapsed_seconds": round(elapsed, 2),
        "failures": [{"file": r["rel"], "error": r["error"]}
                     for r in failed],
        "results": [{
            "file": r["rel"],
            "flags_from": r["flags_how"],
            "rows": len(r["rows"]),
            "seconds": round(r["seconds"], 2),
            "error": r["error"],
        } for r in results],
    }
    if args.summary_json:
        with open(args.summary_json, "w", encoding="utf-8") as f:
            json.dump(summary, f, indent=1)

    print(f"qt-scan-driver: requested={len(requested)} "
          f"scanned={scanned} failed={len(failed)} rows={len(rows)} "
          f"elapsed={elapsed:.1f}s ({file_source})", file=sys.stderr)
    if kind_counts:
        print("rows by kind:", file=sys.stderr)
        for kind, count in sorted(kind_counts.items()):
            print(f"  {kind:<20} {count}", file=sys.stderr)
    if failed:
        print(f"failed files ({len(failed)}):", file=sys.stderr)
        for r in failed:
            print(f"  {r['rel']}: {r['error']}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
