#!/usr/bin/env python3
"""Extract a #@shader-annotated bash function into a normalized JSON description.

Slice A (foundations): structural extraction + determinism check only.
No SPIR-V/GLSL codegen, no type checking beyond the declared subset.

Usage:
  shader_extract.py <file.sh>                 # emit normalized JSON to stdout
  shader_extract.py --check <file.sh>         # exit 0 if extraction is deterministic
  shader_extract.py --expect <ref.json> <file.sh>  # compare against reference JSON
  shader_extract.py --emit <out.json> <file.sh>    # write normalized JSON to file
"""

from __future__ import annotations

import json
import re
import sys
from dataclasses import dataclass, field
from typing import Any

ALLOWED_TYPES = {
    "i32", "u32", "f32", "bool", "int", "uint", "float",
    "vec2", "vec3", "vec4",
    "ivec2", "ivec3", "ivec4", "uvec4",
    "mat4",
    "sampler2D", "sampler2DArray",
    "OvRec", "BlkRec",
}

ALLOWED_BUILTINS = {
    "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4", "uvec4",
    "float", "int", "uint", "bool",
    "textureSize", "texelFetch", "texture",
    "min", "max", "clamp", "mix", "abs", "floor", "sqrt", "dot", "cross", "normalize",
}

ALLOWED_STAGES = {"vertex", "fragment", "compute"}
ALLOWED_MODES = {"exact", "approx"}
ALLOWED_APPROX = {"f32", "f64", "i32"}

SCALAR_TYPES = {"i32", "u32", "f32", "bool"}


class ExtractError(ValueError):
    pass


def _err(kind: str, detail: str, line_no: int | None = None) -> ExtractError:
    where = f" line {line_no}" if line_no is not None else ""
    return ExtractError(f"UNSUPPORTED:{kind}{where}: {detail}")


def _strip_comment(line: str) -> str:
    # Preserve #@ pragmas (handled separately) but strip ordinary comments.
    if line.lstrip().startswith("#@"):
        return line.rstrip("\n")
    # Remove inline comment only when ' #' appears (avoid eating shebang-ish cases).
    out = []
    in_sq = False
    in_dq = False
    i = 0
    while i < len(line):
        ch = line[i]
        if ch == "'" and not in_dq:
            in_sq = not in_sq
            out.append(ch)
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
            out.append(ch)
        elif ch == '#' and not in_sq and not in_dq and (i == 0 or line[i - 1].isspace()):
            break
        else:
            out.append(ch)
        i += 1
    return "".join(out).rstrip()


def _normalize_ws(s: str) -> str:
    return " ".join(s.strip().split())


@dataclass
class ShaderKernel:
    name: str
    mode: dict[str, Any]
    stage: str | None
    inputs: list[dict[str, Any]] = field(default_factory=list)
    outputs: list[dict[str, Any]] = field(default_factory=list)
    uniforms: list[dict[str, Any]] = field(default_factory=list)
    push_constants: list[dict[str, Any]] = field(default_factory=list)
    ssbos: list[dict[str, Any]] = field(default_factory=list)
    builtins: list[dict[str, Any]] = field(default_factory=list)
    params: list[dict[str, Any]] = field(default_factory=list)
    locals: list[dict[str, Any]] = field(default_factory=list)
    body: list[dict[str, Any]] = field(default_factory=list)
    glsl_preamble: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "mode": self.mode,
            "stage": self.stage,
            "inputs": self.inputs,
            "outputs": self.outputs,
            "uniforms": self.uniforms,
            "push_constants": self.push_constants,
            "ssbos": self.ssbos,
            "builtins": self.builtins,
            "params": self.params,
            "locals": self.locals,
            "body": self.body,
            "glsl_preamble": self.glsl_preamble,
        }


def _parse_kv_tokens(tokens: list[str]) -> dict[str, str]:
    out: dict[str, str] = {}
    for tok in tokens:
        if "=" not in tok:
            raise ExtractError(f"UNSUPPORTED:pragma_token: expected key=value, got {tok!r}")
        k, v = tok.split("=", 1)
        if not k or not v:
            raise ExtractError(f"UNSUPPORTED:pragma_token: empty key/value in {tok!r}")
        out[k] = v
    return out


def _parse_mode(line: str, line_no: int) -> dict[str, Any]:
    # #@shader exact | approx=f32 | approx=fixed:Q16.16 [fallback=cpu]
    rest = line[len("#@shader"):].strip()
    if not rest:
        raise _err("pragma", "empty #@shader", line_no)
    parts = rest.split()
    mode: dict[str, Any] = {"kind": None, "precision": None, "fallback": None, "raw": _normalize_ws(rest)}
    # first token is mode
    first = parts[0]
    if first == "exact":
        mode["kind"] = "exact"
    elif first == "approx":
        mode["kind"] = "approx"
        mode["precision"] = "f32"
    elif first.startswith("approx="):
        mode["kind"] = "approx"
        mode["precision"] = first.split("=", 1)[1]
    elif first.startswith("default"):
        # file-scope default handled elsewhere
        mode["kind"] = "default"
        if first == "default" and len(parts) > 1:
            # #@shader default exact|approx=...
            second = parts[1]
            if second == "exact":
                mode["default_kind"] = "exact"
                mode["default_precision"] = None
            elif second == "approx":
                mode["default_kind"] = "approx"
                mode["default_precision"] = "f32"
            elif second.startswith("approx="):
                mode["default_kind"] = "approx"
                mode["default_precision"] = second.split("=", 1)[1]
            else:
                raise _err("pragma", f"bad default mode {second!r}", line_no)
            parts = [first] + parts[2:]
        else:
            raise _err("pragma", "default requires mode", line_no)
    else:
        raise _err("pragma", f"unknown shader mode {first!r}", line_no)

    for tok in parts[1:]:
        if tok == "fallback=cpu":
            mode["fallback"] = "cpu"
        elif tok.startswith("fallback="):
            raise _err("pragma", f"unsupported fallback {tok!r}", line_no)
        else:
            raise _err("pragma", f"unknown shader pragma token {tok!r}", line_no)

    if mode["kind"] == "approx":
        prec = mode["precision"]
        if prec not in ALLOWED_APPROX and not (prec and prec.startswith("fixed:")):
            raise _err("pragma", f"unsupported approx precision {prec!r}", line_no)
        if prec and prec.startswith("fixed:"):
            if not re.fullmatch(r"fixed:Q\d+\.\d+", prec):
                raise _err("pragma", f"bad fixed precision {prec!r}", line_no)
    return mode


def _parse_io_pragma(prefix: str, line: str, line_no: int) -> dict[str, Any]:
    # #@in name: type [k=v ...]
    rest = line[len(prefix):].strip()
    m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)(?:\s+(.*))?$', rest)
    if not m:
        raise _err("pragma", f"bad {prefix.strip()} syntax: {line!r}", line_no)
    name, typ, tail = m.group(1), m.group(2), (m.group(3) or "").strip()
    if typ not in ALLOWED_TYPES:
        raise _err("type", f"unknown type {typ!r} for {name}", line_no)
    toks = tail.split()
    bare: list[str] = []
    kv_tokens: list[str] = []
    for t in toks:
        if "=" in t:
            kv_tokens.append(t)
        else:
            bare.append(t)
    kv = _parse_kv_tokens(kv_tokens) if kv_tokens else {}
    out: dict[str, Any] = {"name": name, "type": typ}
    # normalize known keys
    for k in ("builtin", "location", "set", "binding", "offset"):
        if k in kv:
            v = kv.pop(k)
            if k in ("location", "set", "binding", "offset"):
                if not re.fullmatch(r'-?\d+', v):
                    raise _err("pragma", f"{k} must be integer, got {v!r}", line_no)
                out[k] = int(v)
            else:
                out[k] = v
    if bare:
        out["qualifiers"] = bare
    if kv:
        raise _err("pragma", f"unknown keys {sorted(kv)!r} in {line!r}", line_no)
    return out


def _is_ident(s: str) -> bool:
    return bool(re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', s))


def _parse_number(tok: str) -> dict[str, Any] | None:
    if re.fullmatch(r'-?\d+', tok):
        return {"kind": "lit", "type": "i32", "value": int(tok)}
    if re.fullmatch(r'-?\d+\.\d+', tok):
        # keep source spelling normalized but numeric
        return {"kind": "lit", "type": "f32", "value": float(tok)}
    return None


def _parse_atom(tok: str, line_no: int) -> dict[str, Any]:
    # strip a leading shell-style $ from variable references (e.g. $t, $k)
    if tok.startswith("$"):
        tok = tok[1:]
    if tok in ("true", "false"):
        return {"kind": "lit", "type": "bool", "value": tok == "true"}
    num = _parse_number(tok)
    if num is not None:
        return num
    # field access
    if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+', tok):
        parts = tok.split('.')
        base = parts[0]
        comps = parts[1:]
        node: dict[str, Any] = {"kind": "var", "name": base}
        for c in comps:
            node = {"kind": "field", "object": node, "field": c}
        return node
    if _is_ident(tok):
        return {"kind": "var", "name": tok}
    raise _err("expr", f"unsupported token {tok!r}", line_no)


def _tokenize_expr(s: str, line_no: int) -> list[str]:
    # Tokenizer for call/arith expressions: parens, $, (, ), identifiers, numbers, dots, operators.
    # We keep it simple and whitespace-delimited where possible, but also split parens.
    toks: list[str] = []
    i = 0
    while i < len(s):
        ch = s[i]
        if ch.isspace():
            i += 1
            continue
        if s.startswith('$((', i):
            # find matching ))
            depth = 0
            j = i
            while j < len(s):
                if s.startswith('$((', j):
                    depth += 1
                    j += 2
                    continue
                if s.startswith('))', j) and depth > 0:
                    depth -= 1
                    j += 2
                    if depth == 0:
                        break
                    continue
                j += 1
            if depth != 0:
                raise _err("expr", "unterminated $(( ))", line_no)
            toks.append(s[i:j])
            i = j
            continue
        if s.startswith('$(', i):
            toks.append('$(')
            i += 2
            continue
        if ch == ')':
            toks.append(')')
            i += 1
            continue
        if ch in '(),[]':
            toks.append(ch)
            i += 1
            continue
        # read a bare token (ident/number/field/ operator chars)
        j = i
        while j < len(s) and (not s[j].isspace()) and s[j] not in '(),[]':
            # don't consume start of $(
            if j != i and s.startswith('$(', j):
                break
            j += 1
        tok = s[i:j]
        if not tok:
            raise _err("expr", f"unexpected character {ch!r}", line_no)
        toks.append(tok)
        i = j
    return toks


class _TokStream:
    def __init__(self, toks: list[str], line_no: int):
        self.toks = toks
        self.i = 0
        self.line_no = line_no

    def peek(self) -> str | None:
        return self.toks[self.i] if self.i < len(self.toks) else None

    def pop(self) -> str:
        if self.i >= len(self.toks):
            raise _err("expr", "unexpected end of expression", self.line_no)
        t = self.toks[self.i]
        self.i += 1
        return t

    def at_end(self) -> bool:
        return self.i >= len(self.toks)


def _parse_arith(expr: str, line_no: int) -> dict[str, Any]:
    # expr includes outer $((
    inner = expr[3:-2].strip()
    if not inner:
        raise _err("expr", "empty arithmetic", line_no)
    # tokenize arithmetic: ints, idents (including dot access), operators, parens
    toks: list[str] = []
    i = 0
    while i < len(inner):
        ch = inner[i]
        if ch.isspace():
            i += 1
            continue
        if ch == '$':
            i += 1
            continue
        if ch in '()+-*/%?':
            toks.append(ch)
            i += 1
            continue
        if ch in '[]:':
            toks.append(ch)
            i += 1
            continue
        if ch in '<>!=&|':
            # two-char ops
            two = inner[i:i+2]
            if two in ('==', '!=', '<=', '>=', '&&', '||'):
                toks.append(two)
                i += 2
                continue
            if ch in '<>!' :
                toks.append(ch)
                i += 1
                continue
            raise _err("expr", f"unsupported operator {ch!r} in arithmetic", line_no)
        j = i
        while j < len(inner) and (inner[j].isalnum() or inner[j] in '_.'):
            j += 1
        if j == i:
            raise _err("expr", f"unexpected char {ch!r} in arithmetic {inner!r}", line_no)
        toks.append(inner[i:j])
        i = j

    # Recursive descent precedence: || && ==!= < <= > >= + - * / % unary
    pos = 0

    def peek():
        return toks[pos] if pos < len(toks) else None

    def pop():
        nonlocal pos
        if pos >= len(toks):
            raise _err("expr", "unexpected end of arithmetic", line_no)
        t = toks[pos]
        pos += 1
        return t

    def parse_primary():
        t = peek()
        if t is None:
            raise _err("expr", "unexpected end of arithmetic", line_no)
        if t == '-':
            pop()
            return {"kind": "unary", "op": "-", "arg": parse_primary()}
        if t == '!':
            pop()
            return {"kind": "unary", "op": "!", "arg": parse_primary()}
        if t == '(':
            pop()
            e = parse_ternary()
            if peek() != ')':
                raise _err("expr", "missing ) in arithmetic", line_no)
            pop()
            node = e
        else:
            pop()
            node = _parse_atom(t, line_no)
        # postfix indexing / field access
        while True:
            if peek() == '[':
                pop()
                e = parse_ternary()
                if peek() != ']':
                    raise _err("expr", "missing ] in arithmetic", line_no)
                pop()
                node = {"kind": "index", "object": node,
                        "index": {"kind": "arith", "expr": e}}
            elif peek() == '.':
                pop()
                f = pop()
                node = {"kind": "field", "object": node, "field": f}
            else:
                break
        return node

    def parse_bin(next_fn, ops):
        left = next_fn()
        while peek() in ops:
            op = pop()
            right = next_fn()
            left = {"kind": "binop", "op": op, "left": left, "right": right}
        return left

    def parse_mul():
        return parse_bin(parse_primary, {'*', '/', '%'})

    def parse_add():
        return parse_bin(parse_mul, {'+', '-'})

    def parse_cmp():
        return parse_bin(parse_add, {'<', '<=', '>', '>=', '==', '!='})

    def parse_and():
        return parse_bin(parse_cmp, {'&&'})

    def parse_or():
        return parse_bin(parse_and, {'||'})

    def parse_ternary():
        cond = parse_or()
        if peek() == '?':
            pop()
            a = parse_ternary()
            if peek() != ':':
                raise _err("expr", "missing : in ternary", line_no)
            pop()
            b = parse_ternary()
            return {"kind": "ternary", "cond": cond, "then": a, "else": b}
        return cond

    node = parse_ternary()
    if pos != len(toks):
        raise _err("expr", f"trailing tokens in arithmetic: {toks[pos:]!r}", line_no)
    return {"kind": "arith", "expr": node}


def _parse_call(stream: _TokStream) -> dict[str, Any]:
    # stream is positioned after '$('
    if stream.at_end():
        raise _err("expr", "empty $(...) call", stream.line_no)
    name_tok = stream.pop()
    if not _is_ident(name_tok):
        raise _err("expr", f"bad builtin name {name_tok!r}", stream.line_no)
    if name_tok not in ALLOWED_BUILTINS:
        raise _err("builtin", f"builtin {name_tok!r} not in allowlist", stream.line_no)
    args: list[dict[str, Any]] = []
    while not stream.at_end() and stream.peek() != ')':
        if stream.peek() == ',':
            stream.pop()
            continue
        args.append(_parse_expr_node(stream))
    if stream.peek() != ')':
        raise _err("expr", f"unterminated $(...) call to {name_tok}", stream.line_no)
    stream.pop()  # ')'
    return {"kind": "call", "name": name_tok, "args": args}


def _parse_expr_node(stream: _TokStream) -> dict[str, Any]:
    tok = stream.peek()
    if tok is None:
        raise _err("expr", "unexpected end of expression", stream.line_no)
    if tok == '$(':
        stream.pop()
        return _parse_call(stream)
    if tok.startswith('$(('):
        stream.pop()
        return _parse_arith(tok, stream.line_no)
    if tok == '(':
        stream.pop()
        # parse inner as expr via collecting? fallback: parse atom-ish
        # We'll treat parenthesized expression by recursion on token stream not supported; use arith-ish via _parse_expr on joined remaining impossible. Keep simple: not supported.
        raise _err("expr", "parenthesized expression not supported here", stream.line_no)
    # array constructor: float[3](0.0, -0.5, 0.5) -> array_ctor
    if (tok is not None and _is_ident(tok)
            and stream.i + 4 < len(stream.toks)
            and stream.toks[stream.i + 1] == '['
            and re.fullmatch(r'-?\d+', stream.toks[stream.i + 2])
            and stream.toks[stream.i + 3] == ']'
            and stream.toks[stream.i + 4] == '('):
        elem_type = tok
        stream.pop()  # ident
        stream.pop()  # [
        stream.pop()  # N
        stream.pop()  # ]
        stream.pop()  # (
        args: list[dict[str, Any]] = []
        while not stream.at_end() and stream.peek() != ')':
            if stream.peek() == ',':
                stream.pop()
                continue
            args.append(_parse_expr_node(stream))
        if stream.peek() != ')':
            raise _err("expr", f"unterminated array constructor {elem_type}", stream.line_no)
        stream.pop()  # )
        base = {"kind": "array_ctor", "elem_type": elem_type, "elements": args}
    # constructor call: ident ( ... )
    elif stream.i + 1 < len(stream.toks) and stream.toks[stream.i + 1] == '(' and (tok is not None):
        name = stream.pop()
        stream.pop()  # '('
        args: list[dict[str, Any]] = []
        while not stream.at_end() and stream.peek() != ')':
            if stream.peek() == ',':
                stream.pop()
                continue
            args.append(_parse_expr_node(stream))
        if stream.peek() != ')':
            raise _err("expr", f"unterminated constructor {name}", stream.line_no)
        stream.pop()
        base = {"kind": "ctor", "type": name, "args": args}
    else:
        stream.pop()
        base = _parse_atom(tok, stream.line_no)
    # postfix .field and [index]
    while True:
        p = stream.peek()
        if p == '.':
            stream.pop()
            f = stream.pop()
            base = {"kind": "field", "object": base, "field": f}
        elif p is not None and isinstance(p, str) and p.startswith('.'):
            stream.pop()
            for part in p[1:].split('.'):
                if part:
                    base = {"kind": "field", "object": base, "field": part}
        elif stream.peek() == '[':
            stream.pop()
            # collect tokens until matching ]
            depth = 1
            inner_toks: list[str] = []
            while not stream.at_end() and depth > 0:
                t = stream.peek()
                if t == '[':
                    depth += 1
                    if depth > 1:
                        inner_toks.append(stream.pop())
                    else:
                        stream.pop()
                elif t == ']':
                    depth -= 1
                    if depth == 0:
                        stream.pop()
                        break
                    inner_toks.append(stream.pop())
                else:
                    inner_toks.append(stream.pop())
            inner = " ".join(inner_toks)
            idx = _parse_expr(inner, stream.line_no) if inner.strip() else None
            base = {"kind": "index", "object": base, "index": idx}
        else:
            break
    return base


def _parse_expr(s: str, line_no: int) -> dict[str, Any]:
    s = s.strip()
    if not s:
        raise _err("expr", "empty expression", line_no)
    toks = _tokenize_expr(s, line_no)
    if not toks:
        raise _err("expr", "empty expression", line_no)
    stream = _TokStream(toks, line_no)
    node = _parse_expr_node(stream)
    if not stream.at_end():
        raise _err("expr", f"trailing tokens in expression: {stream.toks[stream.i:]!r}", line_no)
    return node


def _parse_local(line: str, line_no: int) -> dict[str, Any]:
    # local <type> <name> [= <expr>]
    rest = line[len("local"):].strip()
    parts = rest.split(None, 2)
    if len(parts) < 2:
        raise _err("stmt", f"bad local declaration: {line!r}", line_no)
    typ, name = parts[0], parts[1]
    # array type: float[3], int[3], uint[3] (N compile-time const int)
    m_arr = re.fullmatch(r'(float|int|uint)\[(\d+)\]', typ)
    if m_arr:
        pass
    elif typ not in ALLOWED_TYPES:
        raise _err("type", f"unknown local type {typ!r}", line_no)
    if not _is_ident(name):
        raise _err("stmt", f"bad local name {name!r}", line_no)
    decl: dict[str, Any] = {"name": name, "type": typ}
    if len(parts) == 3:
        rhs = parts[2]
        if not rhs.startswith("="):
            raise _err("stmt", f"bad local initializer syntax: {line!r}", line_no)
        decl["init"] = _parse_expr(rhs[1:], line_no)
    return decl


def _parse_assign(line: str, line_no: int) -> dict[str, Any]:
    # name = expr  OR name.comp = expr  OR name[idx] = expr  OR name[idx].comp = expr
    m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*|\[[^\]]*\])*)\s*=\s*(.*)$', line)
    if not m:
        raise _err("stmt", f"unsupported statement: {line!r}", line_no)
    lhs, rhs = m.group(1), m.group(2)
    return {"kind": "assign", "target": lhs, "value": _parse_expr(rhs, line_no)}


def _split_statements(lines: list[tuple[int, str]], start: int, end: int) -> list[dict[str, Any]]:
    # Parse statements in [start, end)
    out: list[dict[str, Any]] = []
    i = start
    while i < end:
        line_no, raw = lines[i]
        line = raw.strip()
        if not line or line == '{' or line == '}':
            i += 1
            continue
        if line.startswith('#@'):
            # pragmas inside body not supported
            raise _err("pragma", "pragma inside function body is not supported in slice A", line_no)
        if line.startswith('local '):
            # local decl is recorded as a statement too? No - locals collected separately; but keep as decl stmt
            # We'll handle in caller by collecting locals; here return a decl marker.
            decl = _parse_local(line, line_no)
            out.append({"kind": "local", **decl})
            i += 1
            continue
        if line.startswith('if '):
            node, i = _parse_if(lines, i, end)
            out.append(node)
            continue
        if line.startswith('for (('):
            node, i = _parse_for(lines, i, end)
            out.append(node)
            continue
        if line in ('fi', 'else', 'done', 'elif') or line.startswith('elif ') or line.startswith('else'):
            # should be handled by parent
            raise _err("stmt", f"unexpected control token {line!r}", line_no)
        if line == 'return' or line.startswith('return '):
            # only bare return or return <expr> not needed; keep simple
            if line == 'return':
                out.append({"kind": "return"})
            else:
                out.append({"kind": "return", "value": _parse_expr(line[len('return '):].strip(), line_no)})
            i += 1
            continue
        # assignment
        if '=' in line:
            out.append(_parse_assign(line, line_no))
            i += 1
            continue
        raise _err("stmt", f"unsupported statement: {line!r}", line_no)
    return out


def _parse_if(lines: list[tuple[int, str]], i: int, end: int) -> tuple[dict[str, Any], int]:
    line_no, raw = lines[i]
    line = raw.strip()
    # if <cond>; then  OR if <cond>  (then on next line)
    m = re.match(r'^if\s+(.*?)(?:;\s*then)?\s*$', line)
    if not m:
        raise _err("stmt", f"bad if: {line!r}", line_no)
    cond_s = m.group(1).strip()
    if not cond_s:
        raise _err("stmt", "empty if condition", line_no)
    # if condition was "if <cond>" without ; then, expect then next
    has_then = line.endswith('then') or '; then' in line
    i += 1
    if not has_then:
        # skip blanks, expect then
        while i < end and lines[i][1].strip() == '':
            i += 1
        if i >= end or lines[i][1].strip() != 'then':
            raise _err("stmt", "expected 'then' after if", line_no)
        i += 1
    # collect then/elif/else branches
    def collect_until(stop_tokens: tuple[str, ...]) -> tuple[list[dict[str, Any]], int, str, int]:
        stmts: list[dict[str, Any]] = []
        j = i2
        while j < end:
            ln, r = lines[j]
            s = r.strip()
            if s == '' or s == '{' or s == '}':
                j += 1
                continue
            if s == 'fi' or s == 'else' or s.startswith('elif '):
                return stmts, j, s, ln
            if s.startswith('if '):
                node, j = _parse_if(lines, j, end)
                stmts.append(node)
                continue
            if s.startswith('for (('):
                node, j = _parse_for(lines, j, end)
                stmts.append(node)
                continue
            if s.startswith('local '):
                stmts.append({"kind": "local", **_parse_local(s, ln)})
                j += 1
                continue
            if s == 'return' or s.startswith('return '):
                stmts.append({"kind": "return"} if s == 'return' else {"kind": "return", "value": _parse_expr(s[len('return '):].strip(), ln)})
                j += 1
                continue
            if '=' in s:
                stmts.append(_parse_assign(s, ln))
                j += 1
                continue
            raise _err("stmt", f"unsupported statement in if: {s!r}", ln)
        raise _err("stmt", "unterminated if (missing fi)", line_no)

    i2 = i
    then_body, j, tok, tok_ln = collect_until(('elif', 'else', 'fi'))
    branches = [{"cond": _parse_expr(cond_s, line_no), "body": then_body}]
    else_body: list[dict[str, Any]] = []
    cur_j = j
    cur_tok = tok
    cur_ln = tok_ln
    while cur_tok.startswith('elif '):
        m2 = re.match(r'^elif\s+(.*?)(?:;\s*then)?\s*$', cur_tok)
        if not m2:
            raise _err("stmt", f"bad elif: {cur_tok!r}", cur_ln)
        econd = m2.group(1).strip()
        has_then2 = cur_tok.endswith('then') or '; then' in cur_tok
        i2 = cur_j + 1
        if not has_then2:
            while i2 < end and lines[i2][1].strip() == '':
                i2 += 1
            if i2 >= end or lines[i2][1].strip() != 'then':
                raise _err("stmt", "expected 'then' after elif", cur_ln)
            i2 += 1
        bbody, cur_j, cur_tok, cur_ln = collect_until(('elif', 'else', 'fi'))
        branches.append({"cond": _parse_expr(econd, cur_ln), "body": bbody})
    if cur_tok == 'else':
        i2 = cur_j + 1
        else_body, cur_j, cur_tok, cur_ln = collect_until(('fi',))
    if cur_tok != 'fi':
        raise _err("stmt", "unterminated if (missing fi)", line_no)
    return {"kind": "if", "branches": branches, "else": else_body}, cur_j + 1


def _parse_for(lines: list[tuple[int, str]], i: int, end: int) -> tuple[dict[str, Any], int]:
    line_no, raw = lines[i]
    line = raw.strip()
    # for ((name=init; name < limit; name+=step)); do
    m = re.match(r'^for\s*\(\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;]+);\s*([A-Za-z_][A-Za-z0-9_]*)\s*([<>=!]+)\s*([^;]+);\s*([A-Za-z_][A-Za-z0-9_]*)\s*(\+=|-=)\s*([^)]+)\)\)\s*;\s*do\s*$', line)
    if not m:
        # allow do on next line
        m2 = re.match(r'^for\s*\(\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;]+);\s*([A-Za-z_][A-Za-z0-9_]*)\s*([<>=!]+)\s*([^;]+);\s*([A-Za-z_][A-Za-z0-9_]*)\s*(\+=|-=)\s*([^)]+)\)\)\s*$', line)
        if not m2:
            raise _err("stmt", f"bad for form (must be bounded const arithmetic for): {line!r}", line_no)
        m = m2
        i += 1
        while i < end and lines[i][1].strip() == '':
            i += 1
        if i >= end or lines[i][1].strip() != 'do':
            raise _err("stmt", "expected 'do' after for", line_no)
    else:
        i += 1
    var = m.group(1)
    init_s = m.group(2).strip()
    cmp_var = m.group(3)
    op = m.group(4).strip()
    limit_s = m.group(5).strip()
    step_var = m.group(6)
    step_op = m.group(7)
    step_s = m.group(8).strip()
    if cmp_var != var or step_var != var:
        raise _err("stmt", "for loop variable must be consistent across init/cmp/step", line_no)
    if op not in ('<', '<=', '>', '>=', '!='):
        raise _err("stmt", f"unsupported for compare op {op!r}", line_no)
    init_n = _parse_const_i32(init_s, line_no, "init")
    limit_n = _parse_const_i32(limit_s, line_no, "limit")
    step_n = _parse_const_i32(step_s, line_no, "step")
    if step_op == '-=':
        step_n = -step_n
    if step_n == 0:
        raise _err("stmt", "for loop step must be non-zero", line_no)
    # collect body until done
    body: list[dict[str, Any]] = []
    while i < end:
        ln, r = lines[i]
        s = r.strip()
        if s == '':
            i += 1
            continue
        if s == 'done':
            i += 1
            return {
                "kind": "for",
                "var": var,
                "init": init_n,
                "cmp": op,
                "limit": limit_n,
                "step": step_n,
                "body": body,
            }, i
        if s.startswith('if '):
            node, i = _parse_if(lines, i, end)
            body.append(node)
            continue
        if s.startswith('for (('):
            node, i = _parse_for(lines, i, end)
            body.append(node)
            continue
        if s.startswith('local '):
            body.append({"kind": "local", **_parse_local(s, ln)})
            i += 1
            continue
        if s == 'return' or s.startswith('return '):
            body.append({"kind": "return"} if s == 'return' else {"kind": "return", "value": _parse_expr(s[len('return '):].strip(), ln)})
            i += 1
            continue
        if '=' in s:
            body.append(_parse_assign(s, ln))
            i += 1
            continue
        raise _err("stmt", f"unsupported statement in for: {s!r}", ln)
    raise _err("stmt", "unterminated for (missing done)", line_no)


def _parse_const_i32(s: str, line_no: int, ctx: str) -> int:
    s = s.strip()
    if not re.fullmatch(r'-?\d+', s):
        raise _err("stmt", f"for loop {ctx} must be constant i32 literal, got {s!r}", line_no)
    return int(s)


def extract_shader(path: str) -> dict[str, Any]:
    with open(path, 'r', encoding='utf-8') as f:
        text = f.read()
    return extract_shader_text(text, source=path)


def extract_shader_text(text: str, source: str = "<input>") -> dict[str, Any]:
    raw_lines = text.splitlines()
    # Collect pragmas and find function
    default_mode: dict[str, Any] | None = None
    pending_mode: dict[str, Any] | None = None
    pending_stage: str | None = None
    pending_inputs: list[dict[str, Any]] = []
    pending_outputs: list[dict[str, Any]] = []
    pending_uniforms: list[dict[str, Any]] = []
    pending_push: list[dict[str, Any]] = []
    pending_ssbo: list[dict[str, Any]] = []
    pending_builtin: list[dict[str, Any]] = []
    # `#@glsl <text>` is a verbatim GLSL line the exact emitter copies out after
    # `#version 450` (slice C). It keeps the shader's comment banner in the bash
    # source of truth instead of in the generated .glsl.
    pending_glsl: list[str] = []

    func_name: str | None = None
    func_start: int | None = None
    func_end: int | None = None

    i = 0
    while i < len(raw_lines):
        line_no = i + 1
        line = raw_lines[i].rstrip("\n")
        stripped = line.strip()
        if stripped.startswith("#@shader_stage "):
            stage = stripped[len("#@shader_stage "):].strip()
            if stage not in ALLOWED_STAGES:
                raise _err("pragma", f"unknown stage {stage!r}", line_no)
            pending_stage = stage
            i += 1
            continue
        if stripped.startswith("#@shader"):
            mode = _parse_mode(stripped, line_no)
            if mode["kind"] == "default":
                if pending_mode is not None:
                    raise _err("pragma", "default cannot follow a pending kernel #@shader", line_no)
                default_mode = {
                    "kind": mode["default_kind"],
                    "precision": mode.get("default_precision"),
                }
            else:
                pending_mode = mode
            i += 1
            continue
        if stripped.startswith("#@glsl "):
            # Keep everything after exactly one separating space: the rest of the
            # line is GLSL bytes, copied verbatim by the exact emitter.
            pending_glsl.append(line.rstrip()[len("#@glsl "):])
            i += 1
            continue
        if stripped.startswith("#@in "):
            pending_inputs.append(_parse_io_pragma("#@in ", stripped, line_no))
            i += 1
            continue
        if stripped.startswith("#@out "):
            pending_outputs.append(_parse_io_pragma("#@out ", stripped, line_no))
            i += 1
            continue
        if stripped.startswith("#@uniform "):
            pending_uniforms.append(_parse_io_pragma("#@uniform ", stripped, line_no))
            i += 1
            continue
        if stripped.startswith("#@push "):
            pending_push.append(_parse_io_pragma("#@push ", stripped, line_no))
            i += 1
            continue
        if stripped.startswith("#@ssbo "):
            rest = stripped[len("#@ssbo "):].strip()
            m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)\s*(.*)$', rest)
            if not m:
                raise _err("pragma", f"bad ssbo: {stripped!r}", line_no)
            name, typ, tail = m.group(1), m.group(2), m.group(3).strip()
            toks = tail.split()
            readonly = "readonly" in toks
            toks = [t for t in toks if t != "readonly"]
            kv = _parse_kv_tokens(toks) if toks else {}
            entry = {"name": name, "type": typ}
            for k in ("binding", "set"):
                if k in kv:
                    v = kv.pop(k)
                    entry[k] = int(v)
            if readonly:
                entry["readonly"] = True
            if kv:
                raise _err("pragma", f"unknown keys {sorted(kv)!r}", line_no)
            pending_ssbo.append(entry)
            i += 1
            continue
        if stripped.startswith("#@builtin "):
            rest = stripped[len("#@builtin "):].strip()
            m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)$', rest)
            if not m:
                raise _err("pragma", f"bad builtin: {stripped!r}", line_no)
            pending_builtin.append({"name": m.group(1), "type": m.group(2)})
            i += 1
            continue

        # function start: name() {
        m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{\s*$', stripped)
        if m:
            if pending_mode is None:
                # not a shader-annotated function; ignore
                # but still skip its body to avoid confusing pragmas
                depth = 0
                j = i
                while j < len(raw_lines):
                    s = raw_lines[j]
                    depth += s.count('{') - s.count('}')
                    if depth <= 0 and j > i:
                        j += 1
                        break
                    j += 1
                i = j
                # reset pending IO pragmas that were not attached to a shader
                pending_stage = None
                pending_inputs = []
                pending_outputs = []
                pending_uniforms = []
                pending_push = []
                pending_glsl = []
                continue
            func_name = m.group(1)
            # find matching closing brace
            depth = 0
            j = i
            while j < len(raw_lines):
                s = raw_lines[j]
                depth += s.count('{') - s.count('}')
                if depth <= 0 and j > i:
                    func_end = j
                    break
                j += 1
            if func_end is None:
                raise _err("syntax", f"unterminated function {func_name}", line_no)
            func_start = i
            break
        i += 1

    if pending_mode is None or func_name is None or func_start is None or func_end is None:
        raise ExtractError("UNSUPPORTED:no_shader: no #@shader-annotated function found")

    # parse body lines
    body_lines: list[tuple[int, str]] = []
    for j in range(func_start + 1, func_end):
        raw = raw_lines[j].rstrip("\n")
        stripped = raw.strip()
        if not stripped or stripped.startswith('#') and not stripped.startswith('#@'):
            continue
        body_lines.append((j + 1, raw))

    body = _split_statements(body_lines, 0, len(body_lines))

    # collect locals summary in source order
    locals_list: list[dict[str, Any]] = []
    def collect_locals(stmts: list[dict[str, Any]]):
        for st in stmts:
            if st["kind"] == "local":
                entry = {"name": st["name"], "type": st["type"]}
                if "init" in st:
                    entry["init"] = st["init"]
                locals_list.append(entry)
            elif st["kind"] == "if":
                for br in st.get("branches", []):
                    collect_locals(br.get("body", []))
                collect_locals(st.get("else", []))
            elif st["kind"] == "for":
                collect_locals(st.get("body", []))
    collect_locals(body)

    # validate outputs/inputs have required fields
    for inp in pending_inputs:
        if "builtin" not in inp and "location" not in inp:
            # allow builtin-less inputs only if explicitly named as interface varying; location recommended
            pass
    for outp in pending_outputs:
        if "location" not in outp and "builtin" not in outp:
            pass

    mode_out = {
        "kind": pending_mode["kind"],
        "precision": pending_mode.get("precision"),
        "fallback": pending_mode.get("fallback"),
    }
    kernel = ShaderKernel(
        name=func_name,
        mode=mode_out,
        stage=pending_stage,
        inputs=pending_inputs,
        outputs=pending_outputs,
        uniforms=pending_uniforms,
        push_constants=pending_push,
        ssbos=pending_ssbo,
        builtins=pending_builtin,
        locals=locals_list,
        body=body,
        glsl_preamble=pending_glsl,
    )
    result = {
        "format": "sh2shader/v0",
        "source": source.replace("\\", "/").split("/")[-1],
        "default_mode": default_mode,
        "kernel": kernel.to_dict(),
    }
    return result


def canonical_json(obj: Any) -> str:
    return json.dumps(obj, sort_keys=True, indent=2, ensure_ascii=False) + "\n"


def _extract_twice(path: str) -> tuple[dict[str, Any], str, str]:
    a = extract_shader(path)
    b = extract_shader(path)
    ja = canonical_json(a)
    jb = canonical_json(b)
    return a, ja, jb


def main(argv: list[str]) -> int:
    args = list(argv[1:])
    check = False
    expect = None
    emit = None
    files: list[str] = []
    it = iter(args)
    for a in it:
        if a == "--check":
            check = True
        elif a == "--expect":
            expect = next(it, None)
            if expect is None:
                print("error: --expect requires a path", file=sys.stderr)
                return 2
        elif a == "--emit":
            emit = next(it, None)
            if emit is None:
                print("error: --emit requires a path", file=sys.stderr)
                return 2
        elif a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        elif a.startswith("-"):
            print(f"error: unknown arg {a}", file=sys.stderr)
            return 2
        else:
            files.append(a)
    if len(files) != 1:
        print("error: expected exactly one <file.sh>", file=sys.stderr)
        return 2
    path = files[0]

    try:
        obj, ja, jb = _extract_twice(path)
    except Exception as e:
        print(f"shader_extract: {e}", file=sys.stderr)
        return 1

    if check:
        if ja != jb:
            print("shader_extract: NON-DETERMINISTIC extraction (two runs differed)", file=sys.stderr)
            # show a small hint
            for i, (la, lb) in enumerate(zip(ja.splitlines(), jb.splitlines()), 1):
                if la != lb:
                    print(f"  first diff line {i}", file=sys.stderr)
                    break
            return 1
        if expect:
            with open(expect, 'r', encoding='utf-8') as f:
                ref = f.read()
            if ref != ja:
                print(f"shader_extract: output differs from expected: {expect}", file=sys.stderr)
                # minimal diff hint
                ref_lines = ref.splitlines()
                out_lines = ja.splitlines()
                for i, (la, lb) in enumerate(zip(out_lines, ref_lines), 1):
                    if la != lb:
                        print(f"  first diff line {i}", file=sys.stderr)
                        print(f"  got:  {la}", file=sys.stderr)
                        print(f"  want: {lb}", file=sys.stderr)
                        break
                if len(out_lines) != len(ref_lines):
                    print(f"  line count: got {len(out_lines)} want {len(ref_lines)}", file=sys.stderr)
                return 1
        print(f"shader_extract: OK ({obj['kernel']['name']}, deterministic{', matches expected' if expect else ''})")
        return 0

    if emit:
        with open(emit, 'w', encoding='utf-8') as f:
            f.write(ja)
        print(f"shader_extract: wrote {emit}", file=sys.stderr)
    else:
        sys.stdout.write(ja)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
