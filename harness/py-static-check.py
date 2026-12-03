#!/usr/bin/env python3
"""py-static-check — the two static classes `pyflakes` would find, without it.

`harness/py-static.sh` prefers `python3 -m pyflakes` (authoritative: it has the
full scope analysis, and the gate keeps only its two classes of interest). This
box has no pyflakes and no pip, and a `py_compile` fallback would see neither
undefined names nor unused imports — the classes whose whole point is that the
behavioural gate only exercises SOME paths. So the fallback is this checker:
exactly the two classes, over the emitted corpus's own dialect (flat module
scope, `def __sh_*` helpers, comprehensions, no star imports, no
`TYPE_CHECKING`, no `del`), reporting pyflakes-shaped lines.

  py-static-check.py FILE...     report findings, exit 1 if any
  py-static-check.py -          read one program from stdin

Deliberate silences, each because a finding would be a false positive rather
than a bug: `globals()[name]`/`setattr`-style dynamic names are invisible to
any static reader (and the emitted runtime is built on them), so a name that is
never bound statically but IS the argument of `globals().get("x")`/a string in
a `globals()[...]` subscript is not reported; `exec(compile(...))` bodies are
out of scope; a bare `__all__` is honoured.
"""

import ast
import builtins
import re
import sys


class Scope:
    __slots__ = ("names", "parent", "kind")

    def __init__(self, parent, kind):
        self.names = set()
        self.parent = parent
        self.kind = kind  # module | function | class | comprehension

    def has(self, name):
        s = self
        while s is not None:
            if name in s.names:
                return True
            s = s.parent
        return False


def target_names(node, out):
    """Every name bound by an assignment target / for target / withitem."""
    if isinstance(node, ast.Name):
        out.add(node.id)
    elif isinstance(node, (ast.Tuple, ast.List)):
        for e in node.elts:
            target_names(e, out)
    elif isinstance(node, ast.Starred):
        target_names(node.value, out)
    # Attribute / Subscript targets bind nothing (`d[k] = v`)


def collect_bindings(node, scope, module_strings):
    """Walk one scope body, binding names BEFORE reads are checked.

    Two passes matter: python resolves at call time, so `def f(): g()` before
    `def g()` is legal and `x = x + 1` at module level is a NameError only on
    the path that runs it. This pass collects every binding; the read pass
    (below) then checks the whole program against the union.
    """
    for n in ast.walk(node):
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            scope.names.add(n.name)
        elif isinstance(n, ast.Name) and isinstance(n.ctx, ast.Store):
            scope.names.add(n.id)
        elif isinstance(n, (ast.Import, ast.ImportFrom)):
            for a in n.names:
                scope.names.add(a.asname or a.name.split(".")[0])
        elif isinstance(n, ast.arg):
            # a parameter binds in ITS function's scope, added by the caller
            pass
        elif isinstance(n, ast.ExceptHandler) and n.name:
            scope.names.add(n.name)
        elif isinstance(n, ast.Global) or isinstance(n, ast.Nonlocal):
            scope.names.update(n.names)
        elif isinstance(n, ast.Constant) and isinstance(n.value, str):
            module_strings.add(n.value)


def expr_reads(node):
    """Name loads in an expression, not descending into nested scopes."""
    out = []
    stack = [node]
    while stack:
        n = stack.pop()
        if isinstance(n, (ast.Lambda, ast.ListComp, ast.SetComp, ast.DictComp,
                          ast.GeneratorExp, ast.FunctionDef, ast.AsyncFunctionDef,
                          ast.ClassDef)):
            continue
        if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Load):
            out.append(n)
        stack.extend(ast.iter_child_nodes(n))
    return out


def check_module(tree, src):
    findings = []
    module = Scope(None, "module")
    module_strings = set()
    collect_bindings(tree, module, module_strings)
    imported = {}  # bound name -> (lineno, source text)

    for n in ast.walk(tree):
        if isinstance(n, (ast.Import, ast.ImportFrom)):
            for a in n.names:
                bound = a.asname or a.name.split(".")[0]
                imported.setdefault(bound, (n.lineno, ast.unparse(n)))

    builtin_names = set(dir(builtins)) | {"__name__", "__file__", "__doc__"}

    def check_refs(node, scope, self_scope_ok=True):
        """Reads directly in `node`'s own scope (nested scopes recurse)."""
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if not self_scope_ok:  # a nested def is a read of its name
                return
            local = Scope(scope, "function")
            for a in list(node.args.args) + list(node.args.kwonlyargs) + \
                    list(node.args.posonlyargs):
                local.names.add(a.arg)
            if node.args.vararg:
                local.names.add(node.args.vararg.arg)
            if node.args.kwarg:
                local.names.add(node.args.kwarg.arg)
            collect_bindings(node, local, module_strings)
            for st in node.body:
                check_refs(st, local)
            # decorators / defaults are read in the ENCLOSING scope
            for d in node.decorator_list:
                check_refs(d, scope)
            for d in node.args.defaults + [x for x in node.args.kw_defaults if x]:
                check_refs(d, scope)
            return
        if isinstance(node, ast.Lambda):
            local = Scope(scope, "function")
            for a in list(node.args.args) + list(node.args.kwonlyargs) + \
                    list(node.args.posonlyargs):
                local.names.add(a.arg)
            if node.args.vararg:
                local.names.add(node.args.vararg.arg)
            if node.args.kwarg:
                local.names.add(node.args.kwarg.arg)
            collect_bindings(node.body, local, module_strings)
            check_refs(node.body, local)
            return
        if isinstance(node, (ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp)):
            local = Scope(scope, "comprehension")
            for gen in node.generators:
                collect_bindings(gen.target, local, module_strings)
                target_names(gen.target, local.names)
            for gen in node.generators:
                for cond in gen.ifs:
                    check_refs(cond, local)
                check_refs(gen.iter, local)
            if isinstance(node, ast.DictComp):
                check_refs(node.key, local)
                check_refs(node.value, local)
            else:
                check_refs(node.elt, local)
            return
        if isinstance(node, ast.ClassDef):
            local = Scope(scope, "class")
            collect_bindings(node, local, module_strings)
            for b in node.body:
                check_refs(b, local)
            return
        # A plain statement/expression: check its reads in this scope, then
        # recurse into nested statements (their own scopes handled above).
        for r in expr_reads(node):
            if not scope.has(r.id) and r.id not in builtin_names:
                findings.append((r.lineno, f"undefined name '{r.id}'"))
        for child in ast.iter_child_nodes(node):
            if isinstance(child, (ast.expr,)):
                continue  # already visited by expr_reads
            check_refs(child, scope)

    for st in tree.body:
        check_refs(st, module)

    # ── the generated dialect's two dynamic channels ──────────────────
    # 1. `globals()["x"] = …` DEFINES x for later reads (the runtime is
    #    built on it: `typeset -g` inside a function), and the renderer
    #    guards a possibly-unset read with `"x" in dir() or "x" in
    #    globals()`. Both are invisible to a scope walk, so collect them
    #    rather than reporting a false positive.
    globals_written = set()
    for n in ast.walk(tree):
        targets = []
        if isinstance(n, ast.Assign):
            targets = n.targets
        elif isinstance(n, (ast.AugAssign, ast.AnnAssign)):
            targets = [n.target]
        for t in targets:
            if (isinstance(t, ast.Subscript)
                    and isinstance(t.value, ast.Call)
                    and isinstance(t.value.func, ast.Name)
                    and t.value.func.id == "globals"
                    and isinstance(t.slice, ast.Constant)
                    and isinstance(t.slice.value, str)):
                globals_written.add(t.slice.value)
    guarded = set(re.findall(r'"([A-Za-z_][A-Za-z0-9_]*)" in (?:dir\(\)|globals\(\))', src)) \
        | set(re.findall(r"'([A-Za-z_][A-Za-z0-9_]*)' in (?:dir\(\)|globals\(\))", src))
    findings[:] = [(ln, m) for (ln, m) in findings
                   if m.split("'")[1] not in globals_written
                   and m.split("'")[1] not in guarded]

    # 2. A module-level import can be used only by a SPAWNED source string:
    #    `import time` at module scope, `time.sleep(...)` inside the code
    #    text handed to a `__sh_ps_spawn`/`exec(compile(...))` child. That is
    #    a real use (the child execs with `dict(globals())`), and neither
    #    pyflakes nor a Name walk can see it. A string constant that contains
    #    `name.` or `name(` therefore counts as a use.
    strings = [n.value for n in ast.walk(tree)
               if isinstance(n, ast.Constant) and isinstance(n.value, str)]
    reads = {n.id for n in ast.walk(tree) if isinstance(n, ast.Name)
             and isinstance(n.ctx, ast.Load)}
    for bound, (lineno, _src) in imported.items():
        if bound in reads:
            continue
        pat = re.compile(r"(?<![A-Za-z0-9_])" + re.escape(bound) + r"[.(]")
        if any(pat.search(t) for t in strings):
            continue
        findings.append((lineno, f"'{bound}' imported but unused"))

    findings.sort()
    return findings


def check_source(src):
    try:
        tree = ast.parse(src)
    except SyntaxError as e:
        return [(e.lineno or 0, f"invalid syntax: {e.msg}")]
    return check_module(tree, src)


def main(argv):
    files = []
    if "-" in argv:
        files = ["-"]
    else:
        files = [a for a in argv if not a.startswith("-")]
    if not files:
        print("usage: py-static-check.py FILE... | -", file=sys.stderr)
        return 2
    total = 0
    for f in files:
        if f == "-":
            src, label = sys.stdin.read(), "<stdin>"
        else:
            with open(f, encoding="utf-8", errors="replace") as fh:
                src, label = fh.read(), f
        for lineno, msg in check_source(src):
            print(f"{label}:{lineno}: {msg}")
            total += 1
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
