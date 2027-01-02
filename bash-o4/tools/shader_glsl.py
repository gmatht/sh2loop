#!/usr/bin/env python3
"""Lower an extracted #@shader bash kernel (sh2shader/v0) to GLSL fragment source.

Slice B: code generation for the supported subset (docs/SHADER_SUBSET.md).
The input is either the `#@shader` bash file itself (via shader_extract.py) or
the extracted JSON; the output is GLSL that is semantically equal to the
hand-written reference for the kernel (for `finalize`: src/fb_spv/finalize.frag.glsl).

Semantic comparison (`--compare`) parses both GLSL sources into a small AST and
compares them after canonicalisation:

  * comments, `#version`, whitespace and statement layout are ignored;
  * every local that is assigned exactly once at top level and is not an
    interface variable is INLINED (`ivec2 size = textureSize(...)` and
    `ivec2 size; size = textureSize(...)` normalise to the same form);
  * multi-component swizzles passed to a constructor are expanded
    (`vec4(c.rgb, 1.0)` == `vec4(c.r, c.g, c.b, 1.0)`);
  * declarations are compared as a sorted set of
    (qualifier, type, name, set, binding, location, builtin).

Anything the comparison cannot see through is reported as a difference, never
silently accepted.

Usage:
  shader_glsl.py <file.sh|file.json>                 # emit GLSL to stdout
  shader_glsl.py --exact <file.sh|file.json>         # byte-exact GLSL (slice C)
  shader_glsl.py --emit <out.glsl> <file.sh|json>   # write GLSL to a file
  shader_glsl.py --exact --emit <out> <file.sh|json># write the exact GLSL
  shader_glsl.py --check <file.sh|file.json>        # determinism + parses (both emitters)
  shader_glsl.py --compare <ref.glsl> <file.sh|json>  # semantic equivalence

Two emitters:

  * the default (slice B) keeps the bash locals as named variables and emits a
    `// Generated from ...` banner — good for reading, semantically equal to the
    hand GLSL, but NOT byte-equal (SPIR-V differs);
  * `--exact` (slice C) is the generator for `src/fb_spv/finalize.frag.glsl`: no
    banner, the kernel's `#@glsl` preamble lines verbatim, one
    `type name = value;` per local in source order (every local assigned once at
    top level), and expressions printed with GLSL precedence so no redundant
    parentheses appear. Its output is byte-identical to the hand file that
    compiles to the committed `finalize.frag.spv`.
"""

from __future__ import annotations

import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import shader_extract as sx  # noqa: E402

# sh2shader/v0 type -> GLSL type
GLSL_TYPE = {
    "i32": "int",
    "u32": "uint",
    "f32": "float",
    "bool": "bool",
    "int": "int",
    "uint": "uint",
    "float": "float",
    "vec2": "vec2",
    "vec3": "vec3",
    "vec4": "vec4",
    "ivec2": "ivec2",
    "ivec3": "ivec3",
    "ivec4": "ivec4",
    "uvec4": "uvec4",
    "mat4": "mat4",
    "sampler2D": "sampler2D",
    "sampler2DArray": "sampler2DArray",
    "OvRec": "OvRec",
    "BlkRec": "BlkRec",
}

# constructor arity, used only for swizzle-argument expansion in the compare path
CONSTRUCTORS = {
    "vec2": 2, "vec3": 3, "vec4": 4,
    "ivec2": 2, "ivec3": 3, "ivec4": 4, "uvec4": 4,
    "float": 1, "int": 1, "uint": 1, "bool": 1,
}


class LowerError(ValueError):
    pass


def _err(detail: str) -> LowerError:
    return LowerError(f"UNSUPPORTED:{detail}")


def glsl_type(typ: str) -> str:
    m = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]', typ)
    if m:
        base = m.group(1)
        n = m.group(2)
        return f"{glsl_type(base)}[{n}]"
    try:
        return GLSL_TYPE[typ]
    except KeyError:
        raise _err(f"type: sh2shader type {typ!r} has no GLSL lowering") from None


# ---------------------------------------------------------------- JSON -> GLSL

def load_kernel(path: str) -> dict:
    if path.endswith(".json"):
        with open(path, "r", encoding="utf-8") as f:
            obj = json.load(f)
    else:
        obj = sx.extract_shader(path)
    if obj.get("format") != "sh2shader/v0":
        raise _err(f"input: expected format sh2shader/v0, got {obj.get('format')!r}")
    return obj


def _fmt_lit(node: dict) -> str:
    typ, val = node["type"], node["value"]
    if typ in ("i32", "u32"):
        return str(int(val))
    if typ == "f32":
        s = repr(float(val))
        if "e" not in s and "E" not in s and "." not in s:
            s += ".0"
        return s
    if typ == "bool":
        return "true" if val else "false"
    raise _err(f"expr: literal of type {typ!r}")


def emit_expr(node: dict) -> str:
    kind = node["kind"]
    if kind == "lit":
        return _fmt_lit(node)
    if kind == "var":
        return node["name"]
    if kind == "field":
        return f"{emit_expr(node['object'])}.{node['field']}"
    if kind == "call":
        return f"{node['name']}({', '.join(emit_expr(a) for a in node['args'])})"
    if kind == "arith":
        return emit_arith(node["expr"])
    if kind == "unary":
        return f"({node['op']}{emit_expr(node['arg'])})"
    if kind == "index":
        return f"{emit_expr(node['object'])}[{emit_expr(node['index'])}]"
    if kind == "ctor":
        return f"{node['type']}({', '.join(emit_expr(a) for a in node['args'])})"
    if kind == "array_ctor":
        n = len(node['elements'])
        return f"{node['elem_type']}[{n}]({', '.join(emit_expr(a) for a in node['elements'])})"
    if kind == "ternary":
        return f"({emit_expr(node['cond'])} ? {emit_expr(node['then'])} : {emit_expr(node['else'])})"
    raise _err(f"expr: node kind {kind!r} has no GLSL lowering")


def emit_arith(node: dict) -> str:
    kind = node["kind"]
    if kind == "binop":
        return f"({emit_arith(node['left'])} {node['op']} {emit_arith(node['right'])})"
    if kind == "unary":
        return f"({node['op']}{emit_arith(node['arg'])})"
    if kind == "ternary":
        return f"({emit_arith(node['cond'])} ? {emit_arith(node['then'])} : {emit_arith(node['else'])})"
    return emit_expr(node)


def _emit_body(stmts: list, ind: str, lines: list, declared: set, local_types: dict | None = None) -> None:
    local_types = local_types or {}
    for st in stmts:
        kind = st["kind"]
        if kind == "local":
            if "init" in st:
                name = st["name"]
                typ = st.get("type") or local_types.get(name)
                if typ is None:
                    lines.append(f"{ind}{name} = {emit_expr(st['init'])};")
                else:
                    m = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]', typ)
                    if m:
                        base = m.group(1)
                        n = m.group(2)
                        lines.append(f"{ind}{glsl_type(base)} {name}[{n}] = {emit_expr(st['init'])};")
                    else:
                        lines.append(f"{ind}{glsl_type(typ)} {name} = {emit_expr(st['init'])};")
                declared.add(name)
            # no-init locals were predeclared
            continue
        if kind == "assign":
            lines.append(f"{ind}{st['target']} = {emit_expr(st['value'])};")
            continue
        if kind == "return":
            if "value" in st:
                lines.append(f"{ind}return {emit_expr(st['value'])};")
            else:
                lines.append(f"{ind}return;")
            continue
        if kind == "if":
            for i, br in enumerate(st["branches"]):
                kw = "if" if i == 0 else "} else if"
                lines.append(f"{ind}{kw} ({emit_expr(br['cond'])}) {{")
                _emit_body(br["body"], ind + "    ", lines, set(declared), local_types)
            if st.get("else"):
                lines.append(f"{ind}}} else {{")
                _emit_body(st["else"], ind + "    ", lines, set(declared), local_types)
            lines.append(f"{ind}}}")
            continue
        if kind == "for":
            var = st["var"]
            # The extractor does not record the loop variable as a `local`, so
            # declare it in the header unless the kernel already declares it.
            decl = "" if var in declared else "int "
            lines.append(
                f"{ind}for ({decl}{var} = {st['init']}; {var} {st['cmp']} "
                f"{st['limit']}; {var} += {st['step']}) {{"
            )
            inner = set(declared) | {var}
            _emit_body(st["body"], ind + "    ", lines, inner, local_types)
            lines.append(f"{ind}}}")
            continue
        raise _err(f"stmt: {kind!r} has no GLSL lowering")


def lower_kernel(obj: dict) -> str:
    k = obj["kernel"]
    stage = k.get("stage")
    if stage not in (None, "fragment", "vertex"):
        raise _err(f"stage: lowering supports fragment/vertex kernels only, got {stage!r}")
    out_names = {o["name"] for o in k["outputs"]}
    lines = ["#version 450"]
    lines.append(
        f"// Generated from {obj.get('source', '<input>')} "
        f"({k['name']}) by tools/shader_glsl.py -- do not edit."
    )
    mode = k.get("mode") or {}
    if mode.get("kind"):
        lines.append(f"// #@shader mode: {mode['kind']}"
                     + (f" approx={mode['precision']}" if mode.get("precision") else ""))
    for push in k["push_constants"]:
        note = f" offset={push['offset']}" if "offset" in push else ""
        lines.append(f"// push constant field: {push['name']} ({push['type']}){note}")
    _emit_decls(k, lines)
    lines.append("void main() {")
    declared: set[str] = set()
    seen_decl: set[str] = set()
    local_types: dict[str, str] = {}
    for loc in k["locals"]:
        if loc["name"] in out_names:
            continue
        if loc["name"] in seen_decl:
            continue
        seen_decl.add(loc["name"])
        local_types[loc["name"]] = loc["type"]
        # Locals with an init are emitted at the local stmt in the body so
        # arrays (which cannot be assigned after declaration) are initialized.
        if "init" in loc:
            continue
        declared.add(loc["name"])
        m = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]', loc["type"])
        if m:
            base = m.group(1)
            n = m.group(2)
            lines.append(f"    {glsl_type(base)} {loc['name']}[{n}];")
        else:
            lines.append(f"    {glsl_type(loc['type'])} {loc['name']};")
    _emit_body(k["body"], "    ", lines, declared, local_types)
    lines.append("}")
    return "\n".join(lines) + "\n"


def _emit_decls(k: dict, lines: list[str]) -> None:
    """Interface declarations (push constants, uniforms, inputs, outputs, ssbos)."""
    if k["push_constants"]:
        lines.append("layout(push_constant) uniform Push {")
        for push in k["push_constants"]:
            lines.append(f"    {glsl_type(push['type'])} {push['name']};")
        lines.append("};")
    for ssbo in k.get("ssbos", []) or []:
        name = ssbo["name"]
        typ = ssbo["type"]
        readonly = "readonly " if ssbo.get("readonly") else ""
        layout_parts = []
        if "set" in ssbo:
            layout_parts.append(f"set = {ssbo['set']}")
        if "binding" in ssbo:
            layout_parts.append(f"binding = {ssbo['binding']}")
        layout = ("layout(std430, " + ", ".join(layout_parts) + ") ") if layout_parts else "layout(std430) "
        block = typ + ("s" if not typ.endswith("s") else "Buf")
        lines.append(f"{layout}{readonly}buffer {block} {{ {typ} {name}[]; }};")
    for u in k["uniforms"]:
        layout = []
        if "set" in u:
            layout.append(f"set = {u['set']}")
        if "binding" in u:
            layout.append(f"binding = {u['binding']}")
        prefix = f"layout({', '.join(layout)}) " if layout else ""
        lines.append(f"{prefix}uniform {glsl_type(u['type'])} {u['name']};")
    for inp in k["inputs"]:
        # A builtin (gl_FragCoord, ...) is implicit in GLSL: never redeclare it.
        if "builtin" in inp:
            continue
        quals = " ".join(inp.get("qualifiers") or [])
        qprefix = (quals + " ") if quals else ""
        prefix = f"layout(location = {inp['location']}) " if "location" in inp else ""
        lines.append(f"{prefix}{qprefix}in {glsl_type(inp['type'])} {inp['name']};")
    for outp in k["outputs"]:
        if "builtin" in outp:
            continue
        if "location" not in outp:
            raise _err(f"decl: output {outp['name']!r} needs location=...")
        quals = " ".join(outp.get("qualifiers") or [])
        qprefix = (quals + " ") if quals else ""
        lines.append(
            f"layout(location = {outp['location']}) {qprefix}out {glsl_type(outp['type'])} "
            f"{outp['name']};"
        )


# ------------------------------------------------- byte-exact emission (slice C)

# GLSL operator precedence for the exact printer. The lowering is emitted with
# the minimum parentheses: a child is parenthesised only when its own operator
# binds looser than the position it fills (left child takes the same level,
# right child one level tighter, i.e. left-associative).
_EXACT_PREC = {
    "||": 2, "&&": 3,
    "==": 4, "!=": 4, "<": 5, "<=": 5, ">": 5, ">=": 5,
    "+": 6, "-": 6, "*": 7, "/": 7, "%": 7,
}
_UNARY_PREC = 8
_ATOM_PREC = 9


def emit_exact_expr(node: dict, min_prec: int = 0) -> str:
    kind = node["kind"]
    if kind == "lit":
        return _fmt_lit(node)
    if kind == "var":
        return node["name"]
    if kind == "field":
        return f"{emit_exact_expr(node['object'], _ATOM_PREC)}.{node['field']}"
    if kind == "call":
        return f"{node['name']}({', '.join(emit_exact_expr(a) for a in node['args'])})"
    if kind == "arith":
        return emit_exact_expr(node["expr"], min_prec)
    if kind == "unary":
        s = f"{node['op']}{emit_exact_expr(node['arg'], _UNARY_PREC)}"
        return f"({s})" if _UNARY_PREC < min_prec else s
    if kind == "binop":
        prec = _EXACT_PREC.get(node["op"])
        if prec is None:
            raise _err(f"expr: operator {node['op']!r} has no exact GLSL lowering")
        s = (f"{emit_exact_expr(node['left'], prec)} {node['op']} "
             f"{emit_exact_expr(node['right'], prec + 1)}")
        return f"({s})" if prec < min_prec else s
    if kind == "index":
        return f"{emit_exact_expr(node['object'], _ATOM_PREC)}[{emit_exact_expr(node['index'], 0)}]"
    if kind == "ctor":
        return f"{node['type']}({', '.join(emit_exact_expr(a) for a in node['args'])})"
    if kind == "array_ctor":
        n = len(node['elements'])
        return f"{node['elem_type']}[{n}]({', '.join(emit_exact_expr(a) for a in node['elements'])})"
    if kind == "ternary":
        s = (f"{emit_exact_expr(node['cond'], 1)} ? "
             f"{emit_exact_expr(node['then'], 1)} : {emit_exact_expr(node['else'], 1)}")
        return f"({s})"
    raise _err(f"expr: node kind {kind!r} has no exact GLSL lowering")


def _emit_exact_body(stmts: list, ind: str, lines: list[str], local_types: dict,
                     out_names: set, assigned: set, nested: bool = False) -> None:
    for st in stmts:
        kind = st["kind"]
        if kind == "local":
            if "init" in st:
                target = st["name"]
                raw = st.get("type") or local_types.get(target)
                typ = glsl_type(raw) if raw else local_types.get(target, "float")
                value = emit_exact_expr(st["init"])
                m = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]', raw or "")
                if m:
                    decl = f"{glsl_type(m.group(1))} {target}[{m.group(2)}] = {value};"
                else:
                    decl = f"{typ} {target} = {value};"
                lines.append(f"{ind}{decl}")
                assigned.add(target)
            continue
        if kind == "assign":
            target = st["target"]
            value = emit_exact_expr(st["value"])
            base, _, comp = target.partition(".")
            if base in out_names or base not in local_types:
                lines.append(f"{ind}{target} = {value};")
                continue
            if comp:
                if base not in assigned:
                    # allow component writes even if not tracked; emit as assignment
                    pass
                lines.append(f"{ind}{target} = {value};")
                continue
            if nested or target in assigned:
                lines.append(f"{ind}{target} = {value};")
                continue
            typ = local_types[target]
            m = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]', typ)
            if m:
                decl = f"{glsl_type(m.group(1))} {target}[{m.group(2)}] = {value};"
            else:
                decl = f"{typ} {target} = {value};"
            lines.append(f"{ind}{decl}")
            assigned.add(target)
            continue
        if kind == "return":
            if "value" in st:
                lines.append(f"{ind}return {emit_exact_expr(st['value'])};")
            else:
                lines.append(f"{ind}return;")
            continue
        if kind == "if":
            for i, br in enumerate(st["branches"]):
                kw = "if" if i == 0 else "} else if"
                lines.append(f"{ind}{kw} ({emit_exact_expr(br['cond'])}) {{")
                _emit_exact_body(br["body"], ind + "    ", lines, local_types,
                                 out_names, assigned, nested=True)
            if st.get("else"):
                lines.append(f"{ind}}} else {{")
                _emit_exact_body(st["else"], ind + "    ", lines, local_types,
                                 out_names, assigned, nested=True)
            lines.append(f"{ind}}}")
            continue
        if kind == "for":
            var = st["var"]
            if var in local_types or var in out_names:
                raise _err(f"stmt: exact mode: loop variable {var!r} shadows a local")
            lines.append(
                f"{ind}for (int {var} = {st['init']}; {var} {st['cmp']} "
                f"{st['limit']}; {var} += {st['step']}) {{"
            )
            _emit_exact_body(st["body"], ind + "    ", lines, local_types,
                             out_names, assigned, nested=True)
            lines.append(f"{ind}}}")
            continue
        raise _err(f"stmt: {kind!r} has no exact GLSL lowering")


def lower_kernel_exact(obj: dict) -> str:
    """Byte-exact lowering (slice C).

    Reproduces the checked-in `src/fb_spv/finalize.frag.glsl` byte for byte from
    the bash kernel: `#version 450`, the `#@glsl` preamble lines verbatim, the
    interface declarations, and a body where every declared local is assigned
    exactly once at top level and is emitted as `type name = value;` in source
    order. No generated banner and no forward declarations, because both would
    change the bytes (and therefore the SPIR-V).
    """
    k = obj["kernel"]
    stage = k.get("stage")
    if stage not in (None, "fragment", "vertex"):
        raise _err(f"stage: exact emission supports fragment/vertex kernels only, got {stage!r}")
    out_names = {o["name"] for o in k["outputs"]}
    local_types: dict[str, str] = {}
    for loc in k["locals"]:
        if loc["name"] in local_types:
            continue
        if loc["name"] in out_names:
            raise _err(f"decl: {loc['name']!r} is both a local and an output")
        local_types[loc["name"]] = glsl_type(loc["type"])
    lines = ["#version 450"]
    lines.extend(k.get("glsl_preamble") or [])
    _emit_decls(k, lines)
    lines.append("void main() {")
    assigned: set[str] = set()
    _emit_exact_body(k["body"], "    ", lines, local_types, out_names, assigned)
    missing = [n for n in local_types if n not in assigned]
    if missing:
        raise _err(f"decl: exact mode: local(s) declared but never assigned: "
                   f"{', '.join(sorted(missing))}")
    lines.append("}")
    return "\n".join(lines) + "\n"



TYPE_WORDS = set(GLSL_TYPE.values()) | {"OvRec", "BlkRec"} | {
    "void", "mat2", "mat3", "double", "dvec2", "dvec3", "dvec4", "sampler3D",
    "samplerCube",
}

_TOKEN_RE = re.compile(
    r"""
      (?P<flt>\d+\.\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)
    | (?P<int>\d+)
    | (?P<id>[A-Za-z_][A-Za-z0-9_]*)
    | (?P<op><<=|>>=|\+\+|--|<<|>>|<=|>=|==|!=|&&|\|\||\+=|-=|\*=|/=
             |[-+*/%<>=!&|^~?:;,.()\[\]{}])
    | (?P<ws>\s+)
    """,
    re.X,
)


def strip_comments(src: str) -> str:
    out = []
    i, n = 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            out.append(src[i])
            i += 1
    return "".join(out)


def tokenize(src: str, label: str) -> list[str]:
    toks = []
    i = 0
    while i < len(src):
        m = _TOKEN_RE.match(src, i)
        if not m:
            raise LowerError(f"{label}: cannot tokenize near {src[i:i + 24]!r}")
        if m.lastgroup != "ws":
            toks.append(m.group())
        i = m.end()
    return toks


class _Parser:
    def __init__(self, toks: list[str], label: str):
        self.t, self.i, self.label = toks, 0, label

    def peek(self, k: int = 0) -> str | None:
        return self.t[self.i + k] if self.i + k < len(self.t) else None

    def next(self) -> str:
        tok = self.peek()
        if tok is None:
            raise LowerError(f"{self.label}: unexpected end of GLSL")
        self.i += 1
        return tok

    def at(self, tok: str) -> bool:
        return self.peek() == tok

    def expect(self, tok: str) -> str:
        got = self.next()
        if got != tok:
            raise LowerError(f"{self.label}: expected {tok!r}, got {got!r}")
        return got

    # -- module ---------------------------------------------------------
    def parse_module(self) -> dict:
        decls: list[dict] = []
        body: list[dict] | None = None
        while True:
            tok = self.peek()
            if tok is None:
                break
            if tok == "layout":
                decls.append(self.parse_layout_decl())
            elif tok in ("uniform", "in", "out"):
                qual = self.next()
                typ = self.next()
                name = self.next()
                tail = self.parse_array_tail()
                self.expect(";")
                decls.append({"qual": qual, "type": typ, "name": name, "layout": {},
                              "array": tail})
            elif tok in TYPE_WORDS and self.peek(1) == "main":
                self.next()
                self.next()
                self.expect("(")
                self.expect(")")
                body = self.parse_block()
                break
            else:
                raise LowerError(f"{self.label}: unsupported top-level token {tok!r}")
        if body is None:
            raise LowerError(f"{self.label}: no void main() found")
        while self.peek() is not None:
            if self.peek() in ("layout", "uniform", "in", "out"):
                self.next()
                continue
            raise LowerError(f"{self.label}: trailing tokens after main()")
        return {"decls": decls, "body": body}

    def parse_array_tail(self) -> str | None:
        if not self.at("["):
            return None
        depth, out = 0, []
        while True:
            tok = self.next()
            out.append(tok)
            if tok == "[":
                depth += 1
            elif tok == "]":
                depth -= 1
                if depth == 0:
                    return "".join(out)

    def parse_layout_decl(self) -> dict:
        self.expect("layout")
        self.expect("(")
        layout: dict = {}
        while not self.at(")"):
            key = self.next()
            if self.at("="):
                self.next()
                val = self.next()
                try:
                    layout[key] = int(val)
                except ValueError:
                    layout[key] = val
            else:
                layout[key] = None
            if self.at(","):
                self.next()
        self.expect(")")
        # optional qualifiers before the storage qualifier
        extra = []
        while self.peek() in ("readonly", "writeonly", "restrict", "coherent",
                              "volatile", "flat", "smooth", "noperspective",
                              "centroid", "sample"):
            extra.append(self.next())
        qual = self.next()
        # allow 'flat out ...' order where flat was consumed but qual is still in/out
        if qual in ("flat", "smooth", "noperspective", "centroid", "sample"):
            extra.append(qual)
            qual = self.next()
        if qual not in ("uniform", "in", "out", "buffer"):
            raise LowerError(f"{self.label}: unsupported qualifier {qual!r}")
        # buffer block form: buffer Name { Type member[]; };
        if qual == "buffer" and self.peek() is not None and self.peek(1) == "{":
            block_name = self.next()
            self.expect("{")
            member_type = None
            while not self.at("}"):
                if self.peek() == ";":
                    self.next()
                    continue
                # member decl: Type name [array];
                mt = self.next()
                mn = self.next()
                self.parse_array_tail()
                self.expect(";")
                if member_type is None:
                    member_type = mt
            self.expect("}")
            self.expect(";")
            return {"qual": qual, "type": member_type or "void", "name": block_name,
                    "layout": layout, "array": None}
        typ = self.next()
        name = self.next()
        tail = self.parse_array_tail()
        self.expect(";")
        return {"qual": qual, "type": typ, "name": name, "layout": layout, "array": tail}

    # -- statements -----------------------------------------------------
    def parse_block(self) -> list[dict]:
        self.expect("{")
        stmts: list[dict] = []
        while not self.at("}"):
            stmts.append(self.parse_stmt())
        self.expect("}")
        return stmts

    def parse_stmt(self) -> dict:
        tok = self.peek()
        if tok is None:
            raise LowerError(f"{self.label}: unexpected end of block")
        if tok == ";":
            self.next()
            return {"kind": "block", "body": []}
        if tok == "{":
            return {"kind": "block", "body": self.parse_block()}
        if tok == "if":
            self.next()
            self.expect("(")
            cond = self.parse_expr()
            self.expect(")")
            then = self.parse_stmt_body()
            els: list[dict] = []
            if self.at("else"):
                self.next()
                els = self.parse_stmt_body()
            return {"kind": "if", "cond": cond, "then": then, "else": els}
        if tok == "for":
            self.next()
            self.expect("(")
            init: dict | None
            if self.at(";"):
                init = None
            elif self.peek() in TYPE_WORDS and self.peek(2) in ("=", ";"):
                typ = self.next()
                name = self.next()
                val = None
                if self.at("="):
                    self.next()
                    val = self.parse_expr()
                init = {"kind": "decl", "type": typ, "name": name, "init": val}
            else:
                target = self.parse_postfix()
                self.expect("=")
                init = {"kind": "assign", "target": target, "value": self.parse_expr()}
            self.expect(";")
            cond = self.parse_expr()
            self.expect(";")
            step = self.parse_assign_like()
            self.expect(")")
            return {"kind": "for", "init": init, "cond": cond, "step": step,
                    "body": self.parse_stmt_body()}
        if tok == "return":
            self.next()
            if self.at(";"):
                self.next()
                return {"kind": "return"}
            val = self.parse_expr()
            self.expect(";")
            return {"kind": "return", "value": val}
        # declaration: <type> <name> [= expr] ;
        if tok in TYPE_WORDS and self.peek(1) is not None and re.fullmatch(
            r"[A-Za-z_][A-Za-z0-9_]*", self.peek(1) or ""
        ):
            typ = self.next()
            name = self.next()
            array = self.parse_array_tail()
            init = None
            if self.at("="):
                self.next()
                init = self.parse_expr()
            self.expect(";")
            return {"kind": "decl", "type": typ, "name": name, "init": init,
                    "array": array}
        st = self.parse_assign_like()
        self.expect(";")
        return st

    def parse_assign_like(self) -> dict:
        target = self.parse_postfix()
        op = self.next()
        if op not in ("=", "+=", "-=", "*=", "/="):
            raise LowerError(f"{self.label}: unsupported assignment operator {op!r}")
        val = self.parse_expr()
        if op != "=":
            val = {"kind": "binop", "op": op[0], "left": target, "right": val}
        return {"kind": "assign", "target": target, "value": val}

    def parse_stmt_body(self) -> list[dict]:
        if self.at("{"):
            return self.parse_block()
        return [self.parse_stmt()]

    # -- expressions ----------------------------------------------------
    def parse_expr(self) -> dict:
        cond = self.parse_bin(0)
        if self.at("?"):
            self.next()
            a = self.parse_expr()
            self.expect(":")
            b = self.parse_expr()
            return {"kind": "ternary", "cond": cond, "a": a, "b": b}
        return cond

    _LEVELS = [("||",), ("&&",), ("==", "!="), ("<", "<=", ">", ">="),
               ("+", "-"), ("*", "/", "%")]

    def parse_bin(self, level: int) -> dict:
        if level >= len(self._LEVELS):
            return self.parse_unary()
        left = self.parse_bin(level + 1)
        while self.peek() in self._LEVELS[level]:
            op = self.next()
            right = self.parse_bin(level + 1)
            left = {"kind": "binop", "op": op, "left": left, "right": right}
        return left

    def parse_unary(self) -> dict:
        if self.peek() in ("-", "+", "!", "~", "++", "--"):
            op = self.next()
            return {"kind": "unary", "op": op, "arg": self.parse_unary()}
        return self.parse_postfix()

    def parse_postfix(self) -> dict:
        node = self.parse_primary()
        while True:
            if self.at("."):
                self.next()
                field = self.next()
                node = {"kind": "field", "obj": node, "field": field}
            elif self.at("("):
                self.next()
                args = []
                while not self.at(")"):
                    args.append(self.parse_expr())
                    if self.at(","):
                        self.next()
                self.expect(")")
                if node["kind"] != "var":
                    raise LowerError(f"{self.label}: call of a non-name expression")
                node = {"kind": "call", "name": node["name"], "args": args}
            elif self.at("["):
                self.next()
                idx = self.parse_expr()
                self.expect("]")
                node = {"kind": "index", "obj": node, "index": idx}
            else:
                return node

    def parse_primary(self) -> dict:
        tok = self.next()
        if re.fullmatch(r"\d+", tok):
            return {"kind": "num", "type": "int", "value": int(tok)}
        if re.fullmatch(r"\d+\.\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?", tok):
            return {"kind": "num", "type": "float", "value": float(tok)}
        if tok == "(":
            e = self.parse_expr()
            self.expect(")")
            return e
        if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", tok):
            name = tok
            # array type constructor suffix: float[3](...)
            if self.at("["):
                tail = self.parse_array_tail()
                name = name + tail
            return {"kind": "var", "name": name}
        raise LowerError(f"{self.label}: unexpected token {tok!r} in expression")


def parse_glsl(src: str, label: str = "<glsl>") -> dict:
    m = re.search(r"^\s*#version\s+(\d+)", src, re.M)
    version = int(m.group(1)) if m else None
    text = strip_comments(src)
    text = "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))
    mod = _Parser(tokenize(text, label), label).parse_module()
    mod["version"] = version
    return mod


# ----------------------------------------------------- canonicalisation/compare

def dump_expr(n: dict) -> str:
    kind = n["kind"]
    if kind == "var":
        return n["name"]
    if kind == "num":
        return f"{n['type']}:{n['value']!r}"
    if kind == "field":
        return f"(. {dump_expr(n['obj'])} {n['field']})"
    if kind == "call":
        return "(call " + n["name"] + (
            "".join(" " + dump_expr(a) for a in n["args"])) + ")"
    if kind == "binop":
        return f"({n['op']} {dump_expr(n['left'])} {dump_expr(n['right'])})"
    if kind == "unary":
        return f"({n['op']} {dump_expr(n['arg'])})"
    if kind == "index":
        return f"([] {dump_expr(n['obj'])} {dump_expr(n['index'])})"
    if kind == "ternary":
        return f"(?: {dump_expr(n['cond'])} {dump_expr(n['a'])} {dump_expr(n['b'])})"
    raise LowerError(f"cannot dump expression kind {kind!r}")


def _base_name(n: dict) -> str | None:
    while n["kind"] == "field":
        n = n["obj"]
    return n["name"] if n["kind"] == "var" else None


def _collect(stmts: list, nested: bool, counts: dict, nested_names: set) -> None:
    for st in stmts:
        kind = st["kind"]
        if kind == "decl":
            if st.get("init") is not None:
                if nested:
                    nested_names.add(st["name"])
                else:
                    counts[st["name"]] = counts.get(st["name"], 0) + 1
        elif kind == "assign":
            base = _base_name(st["target"])
            if base is not None:
                if nested or st["target"]["kind"] != "var":
                    nested_names.add(base)
                else:
                    counts[base] = counts.get(base, 0) + 1
        elif kind == "if":
            _collect(st["then"], True, counts, nested_names)
            _collect(st["else"], True, counts, nested_names)
        elif kind == "for":
            if st["init"] is not None:
                _collect([st["init"]], True, counts, nested_names)
            _collect(st["body"], True, counts, nested_names)
        elif kind == "block":
            _collect(st["body"], nested, counts, nested_names)


def _norm(n: dict, env: dict) -> dict:
    kind = n["kind"]
    if kind == "var":
        return env.get(n["name"], n)
    if kind == "num":
        return n
    if kind == "field":
        return {"kind": "field", "obj": _norm(n["obj"], env), "field": n["field"]}
    if kind == "call":
        args = []
        for a in n["args"]:
            a = _norm(a, env)
            if n["name"] in CONSTRUCTORS and a["kind"] == "field" and len(a["field"]) > 1:
                for comp in a["field"]:
                    args.append({"kind": "field", "obj": a["obj"], "field": comp})
            else:
                args.append(a)
        return {"kind": "call", "name": n["name"], "args": args}
    if kind == "binop":
        return {"kind": "binop", "op": n["op"],
                "left": _norm(n["left"], env), "right": _norm(n["right"], env)}
    if kind == "unary":
        return {"kind": "unary", "op": n["op"], "arg": _norm(n["arg"], env)}
    if kind == "index":
        return {"kind": "index", "obj": _norm(n["obj"], env),
                "index": _norm(n["index"], env)}
    if kind == "ternary":
        return {"kind": "ternary", "cond": _norm(n["cond"], env),
                "a": _norm(n["a"], env), "b": _norm(n["b"], env)}
    raise LowerError(f"cannot normalise expression kind {kind!r}")


def _flatten(stmts: list, inlinable: set, env: dict, out: list) -> None:
    for st in stmts:
        kind = st["kind"]
        if kind == "decl":
            name = st["name"]
            init = st.get("init")
            if name in inlinable:
                if init is not None:
                    env[name] = _norm(init, env)
                continue
            if init is not None:
                out.append({"kind": "decl", "type": st["type"], "name": name,
                            "init": _norm(init, env)})
            else:
                out.append({"kind": "decl", "type": st["type"], "name": name})
            continue
        if kind == "assign":
            target = st["target"]
            if target["kind"] == "var" and target["name"] in inlinable:
                env[target["name"]] = _norm(st["value"], env)
                continue
            out.append({"kind": "assign", "target": _norm(target, env),
                        "value": _norm(st["value"], env)})
            continue
        if kind == "if":
            out.append({"kind": "if", "cond": _norm(st["cond"], env),
                        "then": _sub(st["then"], inlinable, env),
                        "else": _sub(st["else"], inlinable, env)})
            continue
        if kind == "for":
            init = st["init"]
            init = None if init is None else {
                k: (_norm(v, env) if k in ("value", "target") else v)
                for k, v in init.items()}
            out.append({"kind": "for", "init": init, "cond": _norm(st["cond"], env),
                        "step": {"kind": "assign", "target": st["step"]["target"],
                                 "value": _norm(st["step"]["value"], env)},
                        "body": _sub(st["body"], inlinable, env)})
            continue
        if kind == "block":
            _flatten(st["body"], inlinable, env, out)
            continue
        out.append(st)


def _sub(stmts: list, inlinable: set, env: dict) -> list:
    inner = dict(env)  # scoped: values from the enclosing straight-line section
    out: list = []
    _flatten(stmts, inlinable, inner, out)
    return out


def _dump_stmts(stmts: list) -> list[str]:
    lines = []
    for st in stmts:
        kind = st["kind"]
        if kind == "decl":
            lines.append(f"(decl {st['type']} {st['name']}"
                         + (f" {dump_expr(st['init'])}" if st.get("init") else "") + ")")
        elif kind == "assign":
            lines.append(f"(set {dump_expr(st['target'])} {dump_expr(st['value'])})")
        elif kind == "return":
            lines.append("(return" + (f" {dump_expr(st['value'])}" if st.get("value") else "") + ")")
        elif kind == "if":
            lines.append(f"(if {dump_expr(st['cond'])} {_dump_stmts(st['then'])} {_dump_stmts(st['else'])})")
        elif kind == "for":
            lines.append(f"(for {_dump_stmts([st['init']] if st['init'] else [])} "
                         f"{dump_expr(st['cond'])} "
                         f"{_dump_stmts([st['step']])} {_dump_stmts(st['body'])})")
        elif kind == "block":
            lines.append(f"(block {_dump_stmts(st['body'])})")
        else:
            raise LowerError(f"cannot dump statement kind {kind!r}")
    return lines


def canonical(mod: dict, iface: set) -> tuple:
    """Canonical form of a parsed GLSL module for semantic comparison.

    `iface` is the set of names that must NOT be inlined (inputs/uniforms/outs).
    """
    counts: dict[str, int] = {}
    nested: set = set()
    _collect(mod["body"], False, counts, nested)
    inlinable = {n for n, c in counts.items() if c == 1 and n not in nested and n not in iface}
    env: dict = {}
    flat: list = []
    _flatten(mod["body"], inlinable, env, flat)
    decls = tuple(sorted(
        (d["qual"], d["type"], d["name"], d["layout"].get("set"),
         d["layout"].get("binding"), d["layout"].get("location"),
         d["array"], d.get("builtin"))
        for d in mod["decls"]
    ))
    return (mod["version"], decls, tuple(_dump_stmts(flat)))


def kernel_iface(obj: dict) -> set:
    k = obj["kernel"]
    return ({u["name"] for u in k["uniforms"]}
            | {i["name"] for i in k["inputs"]}
            | {o["name"] for o in k["outputs"]}
            | {p["name"] for p in k["push_constants"]})


def _short(s: str, width: int = 240) -> str:
    return s if len(s) <= width else s[:width] + " ..."


def compare(ref_glsl: str, obj: dict, ref_label: str) -> list[str]:
    """Return a list of difference descriptions (empty = semantically equal)."""
    ref_mod = parse_glsl(ref_glsl, ref_label)
    gen = lower_kernel(obj)
    gen_mod = parse_glsl(gen, "<lowered>")
    # builtins are implicit in GLSL, so they never appear as declarations; the
    # interface set only has to cover the names that ARE declarations.
    iface = kernel_iface(obj) | set()
    a = canonical(ref_mod, iface)
    b = canonical(gen_mod, iface)
    diffs = []
    if a[0] != b[0]:
        diffs.append(f"#version: reference {a[0]}, lowered {b[0]}")
    if a[1] != b[1]:
        diffs.append(f"declarations differ:\n  reference: {a[1]}\n  lowered:   {b[1]}")
    if a[2] != b[2]:
        for i in range(max(len(a[2]), len(b[2]))):
            la = a[2][i] if i < len(a[2]) else "<missing>"
            lb = b[2][i] if i < len(b[2]) else "<missing>"
            if la != lb:
                diffs.append(f"body statement {i + 1} differs:\n"
                             f"  reference: {_short(la)}\n  lowered:   {_short(lb)}")
                break
        if len(a[2]) != len(b[2]):
            diffs.append(f"body statement count: reference {len(a[2])}, lowered {len(b[2])}")
    return diffs


# ------------------------------------------------------------------------ main

def main(argv: list[str]) -> int:
    args = list(argv[1:])
    mode = "emit"
    out_path = None
    ref_path = None
    exact = False
    files: list[str] = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--check":
            mode = "check"
        elif a == "--exact":
            exact = True
        elif a == "--compare":
            mode = "compare"
            if i + 1 >= len(args):
                print("error: --compare requires <ref.glsl> <file>", file=sys.stderr)
                return 2
            ref_path = args[i + 1]
            i += 1
        elif a == "--emit":
            if i + 1 >= len(args):
                print("error: --emit requires a path", file=sys.stderr)
                return 2
            out_path = args[i + 1]
            i += 1
        elif a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        elif a.startswith("-"):
            print(f"error: unknown arg {a}", file=sys.stderr)
            return 2
        else:
            files.append(a)
        i += 1
    if len(files) != 1:
        print("error: expected exactly one <file.sh|file.json>", file=sys.stderr)
        return 2
    path = files[0]

    try:
        obj = load_kernel(path)
        glsl = lower_kernel_exact(obj) if exact else lower_kernel(obj)
    except Exception as e:  # noqa: BLE001 - report any lowering failure verbatim
        print(f"shader_glsl: {e}", file=sys.stderr)
        return 1

    if mode == "emit" and out_path is None:
        sys.stdout.write(glsl)
        return 0
    if out_path is not None:
        with open(out_path, "w", encoding="utf-8") as f:
            f.write(glsl)
        print(f"shader_glsl: wrote {out_path}", file=sys.stderr)
        return 0

    if mode == "check":
        again = lower_kernel_exact(load_kernel(path)) if exact else lower_kernel(load_kernel(path))
        if again != glsl:
            print("shader_glsl: NON-DETERMINISTIC lowering (two runs differed)", file=sys.stderr)
            return 1
        try:
            parse_glsl(glsl, "<lowered>")
        except Exception as e:  # noqa: BLE001
            print(f"shader_glsl: lowered GLSL does not parse: {e}", file=sys.stderr)
            return 1
        if not exact:
            # --check covers BOTH emitters: the named-locals lowering (slice B)
            # and the byte-exact one (slice C) that generates finalize.frag.glsl.
            try:
                ex = lower_kernel_exact(obj)
                again = lower_kernel_exact(load_kernel(path))
                if ex != again:
                    raise LowerError("byte-exact lowering is non-deterministic")
                parse_glsl(ex, "<lowered exact>")
            except Exception as e:  # noqa: BLE001
                print(f"shader_glsl: byte-exact lowering failed: {e}", file=sys.stderr)
                return 1
            print(f"shader_glsl: OK ({obj['kernel']['name']}, deterministic, re-parses; "
                  f"exact emitter also OK)")
            return 0
        print(f"shader_glsl: OK ({obj['kernel']['name']}, exact, deterministic, re-parses)")
        return 0

    # compare
    try:
        with open(ref_path, "r", encoding="utf-8") as f:
            ref = f.read()
    except OSError as e:
        print(f"shader_glsl: cannot read reference {ref_path}: {e}", file=sys.stderr)
        return 1
    diffs = compare(ref, obj, ref_path)
    if diffs:
        print(f"shader_glsl: MISMATCH {os.path.basename(ref_path)} vs {obj['kernel']['name']}",
              file=sys.stderr)
        for d in diffs:
            print(f"  {d}", file=sys.stderr)
        return 1
    print(f"shader_glsl: MATCH {os.path.basename(ref_path)} == "
          f"{obj['kernel']['name']} (semantic)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
