#!/usr/bin/env python3
"""Apply the cpp-sh-go C++ emitter to the Qt source tree.

Reads per-file compile flags (DEFINES, INCLUDES, -std) from a build.ninja,
runs g++ -E on each source file, keeps the preprocessed lines from the
main file (same filter as cpp-sh-go's preprocess.go), then runs the
cpp-sh-go emitter on that text and compares the result with the input.

The driver never edits the Qt tree.  It writes a JSON summary (default
/tmp/qt-emit-summary.json), prints a short summary, and can write the
combined diff of transformed files to a patch file (--patch).

This is read-only on the Qt tree.  It needs the cpp-sh-go CLI built
somewhere (--emitter, default /tmp/cpp-sh-go-emit).
"""
from __future__ import annotations

import argparse
import concurrent.futures
import difflib
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import time
from collections import Counter

CXX_EXTS = (".cpp", ".cc", ".cxx")
HDR_EXTS = (".h", ".hh", ".hpp", ".hxx")
# Flags from build.ninja FLAGS that matter to the preprocessor.
KEEP_FLAG_PREFIXES = ("-std=",)

BUILD_EDGE_RE = re.compile(r"^build (\S+): (\S+) (\S+)")
VAR_RE = re.compile(r"^  ([A-Za-z0-9_]+) = (.*)$")
MARKER_RE = re.compile(r'^# \d+ "([^"]*)"')
ERR_PREFIX_RE = re.compile(r"^(?:/[^:]+|[^ :]+):\d+(?::\d+)?: ")


def parse_ninja(path: str):
    """Return (source_path -> flags dict, dir -> first flags dict)."""
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    # Join ninja line continuations.
    text = re.sub(r"\\\n", " ", text)
    lines = text.split("\n")
    edges: dict[str, dict[str, str]] = {}
    i = 0
    while i < len(lines):
        m = BUILD_EDGE_RE.match(lines[i])
        if not m:
            i += 1
            continue
        rule = m.group(2)
        src = m.group(3)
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
            edges[src] = bindings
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
        for fl in shlex.split(raw):
            if fl in ("-Xclang", "-Winvalid-pch"):
                continue
            if fl.startswith(KEEP_FLAG_PREFIXES) or fl.startswith("-D"):
                flags.append(fl)
    return flags


def filter_main_file(pp: str, target: str):
    """Keep lines attributed to target by line markers.

    Returns (filtered_text, line_map) where line_map[i] is the original
    (file, 1-based line) for filtered line i.
    """
    target = os.path.normpath(target)
    out_lines: list[str] = []
    line_map: list[tuple[str, int]] = []
    keep = False
    cur_file = ""
    cur_line = 0
    for line in pp.split("\n"):
        if line.startswith("# ") and MARKER_RE.match(line):
            m = MARKER_RE.match(line)
            cur_file = os.path.normpath(m.group(1))
            rest = line[m.end():].strip().split()
            try:
                cur_line = int(rest[0]) if rest else 0
            except ValueError:
                cur_line = 0
            keep = cur_file == target
            continue
        if keep:
            out_lines.append(line)
            line_map.append((cur_file, cur_line))
            cur_line += 1
    return "\n".join(out_lines) + "\n", line_map


def normalize_error(msg: str) -> str:
    text = msg.strip()
    # first meaningful line only
    for ln in text.splitlines():
        if ln.strip():
            text = ln.strip()
            break
    text = ERR_PREFIX_RE.sub("", text)
    text = re.sub(r"/tmp/[^\s:]+", "<tmp>", text)
    text = re.sub(r"\d+", "N", text)
    return text[:160]


def run_cmd(cmd: list[str], timeout: int):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr, time.time() - t0, False
    except subprocess.TimeoutExpired:
        return -1, "", f"timeout after {timeout}s", time.time() - t0, True
    except OSError as exc:
        return -1, "", str(exc), time.time() - t0, False


def process_one(item: dict, emitter: str, compiler: str, timeout: int,
                tmpdir: str, idnum: int) -> dict:
    src = item["path"]
    rel = item["rel"]
    result = {
        "path": src,
        "rel": rel,
        "kind": item["kind"],  # source | header
        "flags_source": item.get("flags_source", ""),
        "status": "",
        "error": "",
        "error_class": "",
        "base_bytes": 0,
        "out_bytes": 0,
        "hunks": [],
        "diff": "",
        "seconds": 0.0,
    }
    flags = item["flags"]
    arg = os.path.abspath(src)
    if item["kind"] == "header" or item.get("preprocess", True):
        rc, pp, err, secs, timed_out = run_cmd(
            [compiler, "-E", "-x", "c++"] + flags + [arg], timeout)
        result["seconds"] += secs
        if timed_out:
            result["status"] = "timeout"
            result["error"] = err
            result["error_class"] = "preprocess-timeout"
            return result
        if rc != 0:
            result["status"] = "preprocess-failed"
            result["error"] = normalize_error(err)
            result["error_class"] = result["error"]
            return result
        base, line_map = filter_main_file(pp, arg)
        if not base.strip():
            result["status"] = "preprocess-failed"
            result["error"] = "empty preprocessed main-file text"
            result["error_class"] = "empty-preprocessed-text"
            return result
    else:
        with open(src, "r", encoding="utf-8", errors="replace") as f:
            raw = f.read()
        with open(src, "r", encoding="utf-8", errors="replace") as f:
            raw_lines = f.readlines()
        base = raw
        line_map = [("", i + 1) for i in range(len(raw_lines))]

    tmp_pp = os.path.join(tmpdir, f"pp-{idnum}.cpp")
    with open(tmp_pp, "w", encoding="utf-8") as f:
        f.write(base)
    rc, out, err, secs, timed_out = run_cmd(
        [emitter, "--emit-cpp", tmp_pp], timeout)
    result["seconds"] += secs
    try:
        os.unlink(tmp_pp)
    except OSError:
        pass
    if timed_out:
        result["status"] = "timeout"
        result["error"] = err
        result["error_class"] = "emit-timeout"
        return result
    if rc != 0:
        result["status"] = "parse/emit-failed"
        result["error"] = normalize_error(err)
        result["error_class"] = result["error"]
        return result

    result["base_bytes"] = len(base)
    result["out_bytes"] = len(out)
    if out == base:
        result["status"] = "unchanged"
        return result

    result["status"] = "transformed"
    base_lines = base.splitlines()
    out_lines = out.splitlines()
    sm = difflib.SequenceMatcher(None, base_lines, out_lines, autojunk=False)
    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag == "equal":
            continue
        orig_file, orig_line = ("", 0)
        if line_map and i1 < len(line_map):
            orig_file, orig_line = line_map[i1]
        elif line_map:
            orig_file, orig_line = line_map[-1]
        old = base_lines[i1:i2]
        new = out_lines[j1:j2]
        result["hunks"].append({
            "tag": tag,
            "pre_line": i1 + 1,
            "orig_line": orig_line,
            "old": old[:8],
            "new": new[:8],
        })
    diff = difflib.unified_diff(
        base_lines, out_lines,
        fromfile="a/" + rel + " (preprocessed)",
        tofile="b/" + rel + " (emitted)",
        n=2, lineterm="")
    result["diff"] = "\n".join(diff) + "\n"
    return result


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", default="/home/john/src/qt-filc/qtbase",
                    help="Qt source root (read-only)")
    ap.add_argument("--build-dir", default="/home/john/src/qt-filc/build")
    ap.add_argument("--build-ninja", default="")
    ap.add_argument("--emitter", default="/tmp/cpp-sh-go-emit")
    ap.add_argument(
        "--compiler",
        default="/home/john/filc-0.687-linux-x86_64/build/bin/fil++",
        help="preprocessor compiler (fil++ or g++)")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--timeout", type=int, default=30)
    ap.add_argument("--limit", type=int, default=0,
                    help="max files to process (0 = all)")
    ap.add_argument("--include-3rdparty", action="store_true")
    ap.add_argument("--include-headers", action="store_true")
    ap.add_argument("--headers-only", action="store_true")
    ap.add_argument("--summary", default="/tmp/qt-emit-summary.json")
    ap.add_argument("--patch", default="")
    ap.add_argument("--filter", default="",
                    help="only paths containing this substring")
    args = ap.parse_args()

    build_ninja = args.build_ninja or os.path.join(args.build_dir,
                                                   "build.ninja")
    root = os.path.abspath(args.root)
    if not os.path.exists(args.emitter):
        print(f"emitter not found: {args.emitter}", file=sys.stderr)
        return 2
    if not os.path.exists(build_ninja):
        print(f"build.ninja not found: {build_ninja}", file=sys.stderr)
        return 2

    edges = parse_ninja(build_ninja)
    src_root = os.path.join(root, "src")
    flags_by_file: dict[str, tuple[list[str], str]] = {}
    flags_by_dir: dict[str, tuple[list[str], str]] = {}
    for src, bindings in edges.items():
        if not src.endswith(CXX_EXTS):
            continue
        if not os.path.isabs(src):
            src = os.path.normpath(os.path.join(args.build_dir, src))
        if not src.startswith(src_root + os.sep):
            continue
        if "/3rdparty/" in src and not args.include_3rdparty:
            continue
        if not os.path.exists(src):
            continue
        flags = flags_for_bindings(bindings)
        flags_by_file[src] = (flags, src)
        d = os.path.dirname(src)
        if d not in flags_by_dir:
            flags_by_dir[d] = (flags, src)

    items: list[dict] = []
    skipped_headers_no_flags = 0
    if not args.headers_only:
        for src in sorted(flags_by_file):
            if args.filter and args.filter not in src:
                continue
            items.append({
                "path": src,
                "rel": os.path.relpath(src, root),
                "kind": "source",
                "flags": flags_by_file[src][0],
                "flags_source": flags_by_file[src][1],
                "preprocess": True,
            })

    if args.include_headers or args.headers_only:
        hdr_items: list[dict] = []
        for dirpath, dirnames, filenames in os.walk(os.path.join(root, "src")):
            dirnames[:] = [d for d in dirnames
                           if d != "3rdparty" or args.include_3rdparty]
            for name in sorted(filenames):
                if not name.endswith(HDR_EXTS):
                    continue
                src = os.path.join(dirpath, name)
                if args.filter and args.filter not in src:
                    continue
                info = flags_by_dir.get(dirpath)
                if info is None:
                    skipped_headers_no_flags += 1
                    continue
                hdr_items.append({
                    "path": src,
                    "rel": os.path.relpath(src, root),
                    "kind": "header",
                    "flags": info[0],
                    "flags_source": info[1],
                    "preprocess": True,
                })
        hdr_items.sort(key=lambda x: x["path"])
        items.extend(hdr_items)

    if args.limit:
        items = items[:args.limit]

    t0 = time.time()
    results: list[dict] = []
    with tempfile.TemporaryDirectory(prefix="qt-emit-driver.") as tmpdir:
        with concurrent.futures.ThreadPoolExecutor(
                max_workers=max(1, args.jobs)) as ex:
            futs = {
                ex.submit(process_one, it, args.emitter, args.compiler,
                          args.timeout, tmpdir, idx): it
                for idx, it in enumerate(items)
            }
            done = 0
            for fut in concurrent.futures.as_completed(futs):
                it = futs[fut]
                try:
                    res = fut.result()
                except Exception as exc:  # pragma: no cover - defensive
                    res = {
                        "path": it["path"], "rel": it["rel"],
                        "kind": it["kind"], "status": "driver-error",
                        "error": str(exc), "error_class": "driver-error",
                        "flags_source": it.get("flags_source", ""),
                        "base_bytes": 0, "out_bytes": 0, "hunks": [],
                        "diff": "", "seconds": 0.0,
                    }
                results.append(res)
                done += 1
                if done % 50 == 0 or done == len(items):
                    print(f"  {done}/{len(items)} files "
                          f"({time.time() - t0:.1f}s)", file=sys.stderr)

    elapsed = time.time() - t0
    counts = Counter(r["status"] for r in results)
    kind_counts: dict[str, Counter] = {}
    for r in results:
        kind_counts.setdefault(r["kind"], Counter())[r["status"]] += 1
    error_groups: dict[str, dict] = {}
    for r in results:
        if r["status"] in ("preprocess-failed", "parse/emit-failed",
                           "timeout", "driver-error"):
            key = r["error_class"] or "unknown"
            g = error_groups.setdefault(key, {
                "status": r["status"], "count": 0, "samples": [],
            })
            g["count"] += 1
            if len(g["samples"]) < 3 and r["rel"] not in g["samples"]:
                g["samples"].append(r["rel"])

    results.sort(key=lambda r: r["rel"])
    summary = {
        "root": root,
        "build_ninja": build_ninja,
        "emitter": args.emitter,
        "compiler": args.compiler,
        "jobs": args.jobs,
        "timeout": args.timeout,
        "elapsed_seconds": round(elapsed, 1),
        "total": len(results),
        "counts": dict(counts),
        "by_kind": {k: dict(v) for k, v in kind_counts.items()},
        "skipped_headers_no_flags": skipped_headers_no_flags,
        "ninja_edges": len(edges),
        "flags_by_file_sources": len(flags_by_file),
        "error_groups": sorted(error_groups.items(),
                               key=lambda kv: (-kv[1]["count"], kv[0])),
        "transformed": [
            {"rel": r["rel"], "orig_lines": [
                {"line": h["orig_line"], "tag": h["tag"],
                 "old": h["old"], "new": h["new"]}
                for h in r["hunks"]]}
            for r in results if r["status"] == "transformed"
        ],
        "results": results,
    }
    with open(args.summary, "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=1)

    if args.patch:
        parts = [r["diff"] for r in results if r["diff"]]
        if parts:
            with open(args.patch, "w", encoding="utf-8") as f:
                f.write("\n".join(parts))

    print(json.dumps({
        "total": summary["total"],
        "counts": summary["counts"],
        "by_kind": summary["by_kind"],
        "elapsed_seconds": summary["elapsed_seconds"],
        "transformed": [t["rel"] for t in summary["transformed"]],
        "top_errors": [[k, v["count"]] for k, v in
                       summary["error_groups"][:10]],
        "skipped_headers_no_flags": skipped_headers_no_flags,
    }, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
