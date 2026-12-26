#!/usr/bin/env python3
"""Measure cpp-sh-go --parse coverage over the Qt source tree.

The emitter and any scanner built on cpp-sh-go depend on tree-sitter-cpp
parsing the full translation unit.  This script runs the frontend in two
modes over a Qt src tree:

  raw           --parse <file>                (no macro expansion)
  preprocessed  --parse --preprocess --compiler CXX --cpp-flag=... <file>

For the preprocessed mode it extracts per-file DEFINES / INCLUDES and -std
from CMake's build.ninja (the Fil-C build has no compile_commands.json).
Files in build.ninja are tested with "exact" flags.  Files that the current
minimal configure does not build are tested with flags inherited from the
nearest directory / module that is built ("inherited"), on a deterministic
sample (--inherited-sample N, default 4: every Nth file), or all of them
with --inherited-sample 1.  Modules with no build entries at all are not
preprocessed ("no_flags").

Results are cached per (mode, flags-source, file) in a JSONL file so a
restarted run continues where it stopped.  The script prints a summary and
can print markdown tables for harness/filc/qt-parse-coverage.md.

This script is read-only for Qt and cpp-sh-go.  It writes only the cache
file and stdout.
"""
from __future__ import annotations

import argparse
import collections
import concurrent.futures
import datetime
import json
import os
import re
import subprocess
import sys
import time

SOURCE_EXTS = (".cpp", ".cc", ".cxx")


def find_files(root: str) -> list[str]:
    out = []
    for dp, dn, fn in os.walk(root):
        parts = dp.split(os.sep)
        if "3rdparty" in parts:
            dn[:] = []
            continue
        for f in sorted(fn):
            if f.endswith(SOURCE_EXTS):
                out.append(os.path.join(dp, f))
    return sorted(out)


def parse_ninja(ninja_path: str, build_dir: str) -> dict[str, dict[str, str]]:
    """Return source path -> {DEFINES, INCLUDES, FLAGS} from CXX compile edges."""
    entries: dict[str, dict[str, str]] = {}
    cur = None
    build_pat = re.compile(r"^build\s+(\S+):\s+(\S+)\s+(\S+)")
    with open(ninja_path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if line.startswith("build "):
                m = build_pat.match(line)
                if m and "CXX_COMPILER" in m.group(2):
                    src = m.group(3)
                    if not os.path.isabs(src):
                        src = os.path.normpath(os.path.join(build_dir, src))
                    if src not in entries:
                        entries[src] = {"DEFINES": "", "INCLUDES": "", "FLAGS": ""}
                        cur = src
                    else:
                        cur = src
                else:
                    cur = None
            elif cur is not None and line.startswith("  "):
                k, sep, v = line.strip().partition(" = ")
                if sep and k in ("DEFINES", "INCLUDES", "FLAGS"):
                    entries[cur][k] = v
    return entries


def clean_flags(entry: dict[str, str]) -> list[str]:
    """Keep only preprocessing-relevant flags; drop PCH and compile-only flags."""
    flags: list[str] = []
    for tok in entry.get("DEFINES", "").split():
        if tok.startswith(("-D", "-U")):
            flags.append(tok)
    for tok in entry.get("INCLUDES", "").split():
        flags.append(tok)
    for tok in entry.get("FLAGS", "").split():
        if tok.startswith("-std="):
            flags.append(tok)
    return flags


def module_of(root: str, path: str) -> str:
    rel = os.path.relpath(path, root)
    return rel.split(os.sep)[0]


# Modules whose library sources are built by the current minimal configure.
# Other modules (dbus, opengl, tools, most plugins) have no usable flags here.
INHERIT_MODULES = {
    "corelib", "gui", "widgets", "network", "concurrent", "sql", "xml",
    "printsupport", "testlib", "platformsupport", "assets",
}


def inherit_flags(
    path: str, root: str, exact: dict[str, list[str]]
) -> list[str] | None:
    """Use flags from a nearby file in the same built module (nearest
    directory with exact entries, else the module's most common flags)."""
    mod = module_of(root, path)
    if mod not in INHERIT_MODULES:
        return None
    mod_root = os.path.join(root, mod)
    module_entries = [(src, fl) for src, fl in exact.items()
                      if module_of(root, src) == mod]
    if not module_entries:
        return None
    d = os.path.dirname(path)
    while d.startswith(mod_root):
        for src, fl in module_entries:
            if os.path.dirname(src) == d:
                return fl
        d = os.path.dirname(d)
    counts: collections.Counter[tuple[str, ...]] = collections.Counter()
    for _src, fl in module_entries:
        counts[tuple(fl)] += 1
    return list(counts.most_common(1)[0][0])


def compiler_from_ninja(ninja_path: str) -> str:
    """Find the C++ compiler path from the rules file next to build.ninja."""
    rules = os.path.join(os.path.dirname(ninja_path), "CMakeFiles", "rules.ninja")
    cxx: str = ""
    any_compiler: str = ""
    for path in (ninja_path, rules):
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as fh:
                rule = ""
                for line in fh:
                    m = re.match(r"rule (\S+)", line)
                    if m:
                        rule = m.group(1)
                        continue
                    if "command = " in line and " -c " in line:
                        mc = re.search(r"command = .*?(\/\S+)?\s+\$DEFINES", line)
                        # Prefer the absolute path immediately before $DEFINES.
                        m = re.search(r"(/\S+)\s+\$\{?DEFINES", line)
                        cand = m.group(1) if m else ""
                        if not cand:
                            m = re.search(r"(\S+)\s+\$\{?DEFINES", line)
                            cand = m.group(1) if m else ""
                        if cand and not any_compiler:
                            any_compiler = cand
                        if cand and "CXX" in rule:
                            cxx = cand
        except OSError:
            continue
        if cxx:
            return cxx
    return any_compiler


def normalize_error(msg: str) -> tuple[str, str]:
    """Return (kind, signature) from a frontend stderr line."""
    m = re.search(r"C\+\+ syntax error at line (\d+): (.*)", msg)
    if m:
        detail = m.group(2).strip()
        return "parse", detail
    m = re.search(r"preprocess failed \(([^)]*)\):\s*(.*)", msg, re.S)
    if m:
        detail = m.group(2).strip()
        hdr = re.search(r"fatal error:\s*([^:\n]+):\s*No such file or directory", detail)
        if hdr:
            return "missing-header", hdr.group(1).strip()
        first = detail.splitlines()[0] if detail else m.group(1)
        first = re.sub(r"^/.*?:\d+:\d+:\s*", "", first)
        first = re.sub(r"^In file included from.*", "include chain error", first)
        if len(first) > 100:
            first = first[:97] + "..."
        return "preprocess", first
    if "deadline exceeded" in msg or "timed out" in msg:
        return "timeout", "timeout"
    first = msg.strip().splitlines()[0] if msg.strip() else "unknown"
    if len(first) > 100:
        first = first[:97] + "..."
    return "other", first


def error_line(msg: str) -> int:
    m = re.search(r"C\+\+ syntax error at line (\d+):", msg)
    return int(m.group(1)) if m else 0


def filtered_preprocessed(path: str, compiler: str, flags: list[str]) -> list[str]:
    """Run the compiler preprocessor and keep only lines from path (same
    rule as cpp-sh-go preprocess.go filterMainFile)."""
    cmd = [compiler, "-E", "-x", "c++"] + flags + [path]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    if r.returncode != 0:
        raise RuntimeError(r.stderr[:300])
    target = os.path.normpath(os.path.abspath(path))
    keep = False
    out: list[str] = []
    for line in r.stdout.split("\n"):
        if line.startswith("# "):
            i = line.find('"')
            if i >= 0:
                j = line.find('"', i + 1)
                if j > 0:
                    name = line[i + 1 : j]
                    keep = os.path.normpath(name) == target
                    continue
        if keep:
            out.append(line)
    return out


def run_one(
    path: str,
    mode: str,
    binary: str,
    compiler: str,
    flags: list[str],
    timeout: int,
) -> dict:
    cmd = [binary, "--parse"]
    if mode == "preprocessed":
        cmd += ["--preprocess", "--compiler", compiler]
        cmd += ["--cpp-flag=" + f for f in flags]
    cmd.append(path)
    t0 = time.time()
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        rc, err = r.returncode, r.stderr.strip()
    except subprocess.TimeoutExpired:
        rc, err = 124, "timeout"
    elapsed = round(time.time() - t0, 2)
    rec = {"file": path, "rc": rc, "err": err, "line": error_line(err),
           "sec": elapsed}
    if rc == 0:
        rec["kind"], rec["sig"] = "ok", ""
    else:
        kind, sig = normalize_error(err)
        rec["kind"], rec["sig"] = kind, sig
    return rec


def load_cache(path: str) -> dict[tuple, dict]:
    cache: dict[tuple, dict] = {}
    if not os.path.exists(path):
        return cache
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                r = json.loads(line)
            except json.JSONDecodeError:
                continue
            cache[(r["mode"], r["src"], r["file"])] = r
    return cache


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="/home/john/src/qt-filc/qtbase/src")
    ap.add_argument("--build-dir", default="/home/john/src/qt-filc/build")
    ap.add_argument("--ninja", default="")
    ap.add_argument("--binary", default="/tmp/cpp-sh-go-parse")
    ap.add_argument("--compiler", default="")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--timeout", type=int, default=90)
    ap.add_argument("--cache", default="/tmp/qt-parse-coverage-cache.jsonl")
    ap.add_argument("--inherited-sample", type=int, default=4,
                    help="test every Nth uncovered file with inherited flags; 0 disables")
    ap.add_argument("--raw-limit", type=int, default=0)
    ap.add_argument("--pre-limit", type=int, default=0)
    ap.add_argument("--max-context", type=int, default=20)
    ap.add_argument("--markdown", action="store_true")
    ap.add_argument("--json-out", default="")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    ninja = args.ninja or os.path.join(args.build_dir, "build.ninja")
    compiler = args.compiler or compiler_from_ninja(ninja)
    if not compiler:
        print("error: cannot find compiler; pass --compiler", file=sys.stderr)
        return 2

    files = find_files(root)
    entries = parse_ninja(ninja, args.build_dir)
    exact: dict[str, list[str]] = {}
    for src, ent in entries.items():
        if os.path.exists(src):
            exact[src] = clean_flags(ent)

    # Build the test plan.
    plan: list[tuple[str, str, list[str]]] = []  # (mode, flags_src, file)
    for f in files:
        plan.append(("raw", "none", f))
    exact_files = [f for f in files if f in exact]
    inherited_files = []
    no_flags = 0
    uncovered = [f for f in files if f not in exact]
    for i, f in enumerate(uncovered):
        if args.inherited_sample <= 0:
            continue
        if i % args.inherited_sample != 0:
            continue
        fl = inherit_flags(f, root, exact)
        if fl is None:
            no_flags += 1
            continue
        inherited_files.append((f, fl))
    for f in exact_files:
        plan.append(("preprocessed", "exact", f))
    for f, fl in inherited_files:
        plan.append(("preprocessed", "inherited", f))

    pre_plan: list[tuple[str, str, list[str]]] = []
    if args.raw_limit:
        raw_plan = [p for p in plan if p[0] == "raw"][: args.raw_limit]
    else:
        raw_plan = [p for p in plan if p[0] == "raw"]
    pre_plan = [p for p in plan if p[0] == "preprocessed"]
    if args.pre_limit:
        pre_plan = pre_plan[: args.pre_limit]

    cache = load_cache(args.cache)
    flags_map: dict[str, list[str]] = dict(exact)
    for f, fl in inherited_files:
        flags_map.setdefault(f, fl)

    print(
        f"root={root} files={len(files)} exact={len(exact_files)} "
        f"inherited_sample={len(inherited_files)} no_flags={no_flags} "
        f"compiler={os.path.basename(compiler)} jobs={args.jobs}",
        file=sys.stderr,
    )

    todo = []
    for mode, flags_src, f in raw_plan + pre_plan:
        key = (mode, flags_src, f)
        if key in cache:
            continue
        if mode == "raw":
            todo.append((mode, flags_src, f, []))
        else:
            todo.append((mode, flags_src, f, flags_map[f]))

    print(f"todo={len(todo)} cached={len(raw_plan) + len(pre_plan) - len(todo)}",
          file=sys.stderr)
    results: dict[tuple, dict] = dict(cache)
    t0 = time.time()
    done = 0
    with open(args.cache, "a", encoding="utf-8") as cache_fh:
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
            futs = {
                ex.submit(run_one, f, mode, args.binary, compiler, fl, args.timeout):
                    (mode, flags_src, f)
                for mode, flags_src, f, fl in todo
            }
            for fut in concurrent.futures.as_completed(futs):
                mode, flags_src, f = futs[fut]
                try:
                    rec = fut.result()
                except Exception as e:  # pragma: no cover
                    rec = {"file": f, "rc": -1, "err": str(e), "line": 0,
                           "sec": 0, "kind": "other", "sig": str(e)[:100]}
                rec.update({"mode": mode, "src": flags_src})
                results[(mode, flags_src, f)] = rec
                cache_fh.write(json.dumps(rec) + "\n")
                cache_fh.flush()
                done += 1
                if done % 50 == 0:
                    print(f"  {done}/{len(todo)} elapsed={time.time()-t0:.0f}s",
                          file=sys.stderr)

    def summarize(mode: str, src: str, file_list: list[str]) -> dict:
        tested = passed = 0
        by_mod: dict[str, list[int]] = collections.defaultdict(lambda: [0, 0])
        errs: dict[tuple[str, str], dict] = {}
        timeouts = 0
        for f in file_list:
            rec = results.get((mode, src, f))
            if rec is None:
                continue
            tested += 1
            mod = module_of(root, f)
            by_mod[mod][0] += 1
            if rec["rc"] == 0:
                passed += 1
                by_mod[mod][1] += 1
            else:
                key = (rec.get("kind", "other"), rec.get("sig", ""))
                e = errs.setdefault(key, {"count": 0, "example": rec})
                e["count"] += 1
                if rec.get("kind") == "timeout":
                    timeouts += 1
        err_list = [
            {"kind": k, "sig": s, "count": v["count"], "example": v["example"]}
            for (k, s), v in sorted(errs.items(), key=lambda kv: (-kv[1]["count"], kv[0]))
        ]
        return {"tested": tested, "passed": passed, "failed": tested - passed,
                "timeouts": timeouts, "by_module": dict(sorted(by_mod.items())),
                "errors": err_list}

    raw_list = [f for _, _, f in raw_plan]
    exact_only = [f for m, s, f in pre_plan if m == "preprocessed" and s == "exact"]
    inherited_only = [f for m, s, f in pre_plan if m == "preprocessed" and s == "inherited"]

    def raw_subset(subset: list[str]) -> dict:
        tested = passed = 0
        for f in subset:
            rec = results.get(("raw", "none", f))
            if rec is None:
                continue
            tested += 1
            if rec["rc"] == 0:
                passed += 1
        return {"tested": tested, "passed": passed}

    doc_files = [f for f in files if "/doc/" in f]
    prod_files = [f for f in files if "/doc/" not in f]

    report = {
        "generated": datetime.datetime.now().isoformat(timespec="seconds"),
        "root": root,
        "build_dir": args.build_dir,
        "compiler": compiler,
        "binary": args.binary,
        "files_total": len(files),
        "exact_flagged": len(exact_files),
        "inherited_sample_n": args.inherited_sample,
        "inherited_tested": len(inherited_only),
        "no_flags": no_flags,
        "raw": summarize("raw", "none", raw_list),
        "raw_doc": raw_subset(doc_files),
        "raw_non_doc": raw_subset(prod_files),
        "preprocessed_exact": summarize("preprocessed", "exact", exact_only),
        "preprocessed_inherited": summarize("preprocessed", "inherited", inherited_only),
    }

    # Fetch source context for one example per parse-error signature.
    ctx_cache: dict[str, list[str] | None] = {}
    for section_name in ("raw", "preprocessed_exact", "preprocessed_inherited"):
        sec = report[section_name]
        shown = 0
        for err in sec["errors"]:
            ex = err["example"]
            if err["kind"] != "parse" or shown >= args.max_context:
                continue
            path = ex["file"]
            line = ex["line"]
            if not line:
                continue
            try:
                if section_name == "raw":
                    with open(path, "r", encoding="utf-8", errors="replace") as fh:
                        lines = fh.read().split("\n")
                else:
                    if path not in ctx_cache:
                        try:
                            ctx_cache[path] = filtered_preprocessed(
                                path, compiler, flags_map[path])
                        except Exception:
                            ctx_cache[path] = None
                    lines = ctx_cache[path]
                if lines and 1 <= line <= len(lines):
                    err["example_text"] = lines[line - 1].strip()[:200]
                    err["example_prev"] = (
                        lines[line - 2].strip()[:200] if line >= 2 else "")
            except OSError:
                pass
            shown += 1

    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2)

    if args.markdown:
        print_markdown(report, files, exact_files, inherited_files)
    else:
        print(json.dumps({
            k: v for k, v in report.items()
            if k not in ("raw", "preprocessed_exact", "preprocessed_inherited")
        }, indent=2))
        for name in ("raw", "preprocessed_exact", "preprocessed_inherited"):
            sec = report[name]
            print(f"{name}: {sec['passed']}/{sec['tested']} passed")
            for err in sec["errors"][:12]:
                ex = err["example"]
                print(f"  {err['count']:4d}  {err['kind']}: {err['sig']}  "
                      f"[{os.path.relpath(ex['file'], root)}:{ex['line']}]")
    return 0


def pct(a: int, b: int) -> str:
    return f"{100.0 * a / b:.1f}%" if b else "-"


def print_markdown(report: dict, files: list[str], exact_files: list[str],
                   inherited_files: list) -> None:
    root = report["root"]
    print(f"Generated: {report['generated']}")
    print(f"Root: `{root}`")
    print(f"Compiler: `{report['compiler']}`")
    print(f"Source files (non-3rdparty, .cpp/.cc/.cxx): **{report['files_total']}**")
    print(f"Build.ninja exact flags: **{report['exact_flagged']}** files; "
          f"inherited-flags sample: **{report['inherited_tested']}** "
          f"(every {report['inherited_sample_n']}th uncovered file); "
          f"no_flags skipped: {report['no_flags']}")
    print()
    print("## Pass rates")
    print()
    print("| Module | Files | Raw passed | Preprocessed (exact) | Preprocessed (inherited sample) |")
    print("|---|---:|---:|---:|---:|")
    mods = sorted({module_of(root, f) for f in files})
    for mod in mods:
        total = sum(1 for f in files if module_of(root, f) == mod)
        cells = []
        for secname in ("raw", "preprocessed_exact", "preprocessed_inherited"):
            sec = report[secname]["by_module"].get(mod)
            cells.append(f"{sec[1]}/{sec[0]}" if sec else "-")
        print(f"| {mod} | {total} | {cells[0]} | {cells[1]} | {cells[2]} |")
    print("Totals:")
    for name, label in (
        ("raw", "Raw `--parse`"),
        ("preprocessed_exact", "Preprocessed `--parse` (exact flags)"),
        ("preprocessed_inherited", "Preprocessed `--parse` (inherited sample)"),
    ):
        sec = report[name]
        print(f"- {label}: {sec['passed']}/{sec['tested']} passed "
              f"({pct(sec['passed'], sec['tested'])}), "
              f"{sec['failed']} failed, {sec['timeouts']} timeouts")
    for key, label in (("raw_doc", "doc snippets"), ("raw_non_doc", "non-doc sources")):
        sec = report[key]
        print(f"- Raw `--parse` on {label}: {sec['passed']}/{sec['tested']} "
              f"passed ({pct(sec['passed'], sec['tested'])})")
    print()
    for name, label in (
        ("raw", "Raw parse failures"),
        ("preprocessed_exact", "Preprocessed parse failures (exact flags)"),
        ("preprocessed_inherited", "Preprocessed parse failures (inherited flags)"),
    ):
        sec = report[name]
        print(f"## {label}")
        print()
        print("| Count | Kind | Signature | Example |")
        print("|---:|---|---|---|")
        for err in sec["errors"][:30]:
            ex = err["example"]
            rel = os.path.relpath(ex["file"], root)
            text = err.get("example_text", "")
            exs = f"`{rel}:{ex['line']}`"
            if text:
                exs += f" — `{text}`"
            sig = err["sig"].replace("|", "\\|")
            print(f"| {err['count']} | {err['kind']} | `{sig}` | {exs} |")
        print()


if __name__ == "__main__":
    sys.exit(main())
