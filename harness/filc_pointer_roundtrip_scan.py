#!/usr/bin/env python3
"""Find pointer -> integer -> pointer paths in C/C++ source (default: Qt qtbase).

The scanner looks for:
  1. a pointer cast to a pointer-sized integer type (reinterpret_cast,
     static_cast, functional cast, or C-style cast), and
  2. a later cast of a value derived from that integer back to a pointer,
     where the resulting pointer is used as a pointer (dereferenced, or
     returned from a function that callers dereference).

It is deliberately conservative: it follows locals, integer fields and
simple function return/parameter flows inside one file, plus a small
cross-file fixed point for tainted field names and integer-returning
helpers.  It does not rewrite any source.

Output is a site table (TSV or human readable) with file, line, pattern,
source line, and dereference evidence.
"""
from __future__ import annotations

import argparse
import bisect
import collections
import os
import re
import subprocess
import sys
import time
from dataclasses import dataclass, field
from typing import Optional

# Pointer-sized / pointer-capable integer types.  Keep this list focused:
# tagged pointers in Qt are normally stored in one of these.
INT_TYPES = (
    r"(?:std::)?(?:uintptr_t|intptr_t|quintptr|qintptr|quint64|qint64|"
    r"uint64_t|int64_t|size_t|ssize_t|qptrdiff|quintptr_t|intptr_t)"
)
INT_TYPE_EXACT = re.compile(rf"^(?:const\s+|volatile\s+|std::)*({INT_TYPES})$")
INT_WORD = re.compile(rf"\b(?:{INT_TYPES})\b")
CPP_EXTENSIONS = (".c", ".cc", ".cpp", ".cxx", ".h", ".hh", ".hpp", ".hxx", ".m", ".mm")

CONTROL_KEYWORDS = {
    "if", "for", "while", "switch", "catch", "else", "do", "try",
    "class", "struct", "union", "namespace", "enum", "extern", "return",
    "sizeof", "alignof", "decltype", "static_assert", "defined",
}
DECL_KEYWORDS = {
    "const", "volatile", "static", "constexpr", "consteval", "mutable",
    "inline", "extern", "explicit", "friend", "virtual", "override",
    "final", "noexcept", "thread_local", "register", "auto",
}
TYPE_LIKE = {
    "auto", "void", "bool", "char", "signed", "unsigned", "short", "int",
    "long", "float", "double", "wchar_t", "char8_t", "char16_t", "char32_t",
    "size_t", "ssize_t", "ptrdiff_t", "intptr_t", "uintptr_t", "quintptr",
    "qintptr", "qsizetype", "qptrdiff", "uchar", "ushort", "uint", "ulong",
    "qint8", "quint8", "qint16", "quint16", "qint32", "quint32", "qint64",
    "quint64", "qreal", "qfloat16", "T", "U", "V", "std",
}


@dataclass
class Function:
    name: str
    short_name: str
    start: int          # offset of opening '{'
    end: int            # offset of matching '}'
    sig_start: int      # start of signature prefix used
    body_start: int
    params: list        # list of (name, type_text, is_pointer, is_int)
    returns_pointer: bool
    returns_integer: bool
    line: int
    fid: int = -1


@dataclass
class ClassInfo:
    name: str
    start: int
    end: int
    line: int


@dataclass
class SourceCast:
    """A pointer-to-integer cast."""
    start: int
    end: int
    line: int
    expr: str
    style: str
    target: Optional[str] = None
    target_kind: str = "unknown"   # field/local/global/return/param
    target_func: Optional[Function] = None
    origin_id: int = -1


@dataclass
class RoundTrip:
    file: str
    line: int
    pattern: str
    source_line: int
    source_expr: str
    cast_expr: str
    cast_type: str
    status: str
    deref_at: str = ""
    detail: str = ""
    returned_func: str = ""
    returned_line: int = 0


@dataclass
class Origin:
    oid: int
    line: int
    expr: str
    how: str
    target: str
    target_kind: str


_BLANK_TABLE = {i: 32 for i in range(256) if i != 10}
_TOKEN_RE = re.compile(
    r'''//[^\n]*
      | /\*.*?\*/
      | R"(?P<delim>[^()\\\s]{0,16})\(.*?\)(?P=delim)"
      | "(?:\\.|[^"\\\n])*"
      | '(?:\\.|[^'\\\n])*'
    ''',
    re.S | re.X,
)


def blank_comments_and_strings(text: str) -> str:
    """Replace comments and string/character literals with spaces, keeping newlines."""
    if not any(ch in text for ch in "/\"'"):
        return text
    return _TOKEN_RE.sub(lambda m: m.group(0).translate(_BLANK_TABLE), text)


def match_close(text: str, open_idx: int) -> int:
    """Return index just after the matching close delimiter, or -1."""
    pairs = {"(": ")", "[": "]", "{": "}"}
    if open_idx >= len(text) or text[open_idx] not in pairs:
        return -1
    op = text[open_idx]
    cl = pairs[op]
    depth = 0
    for i in range(open_idx, len(text)):
        ch = text[i]
        if ch == op:
            depth += 1
        elif ch == cl:
            depth -= 1
            if depth == 0:
                return i + 1
    return -1


def split_top_level(s: str, sep: str = ",") -> list:
    parts = []
    start = 0
    paren = bracket = brace = angle = 0
    for i, ch in enumerate(s):
        if ch == "(":
            paren += 1
        elif ch == ")":
            paren = max(0, paren - 1)
        elif ch == "[":
            bracket += 1
        elif ch == "]":
            bracket = max(0, bracket - 1)
        elif ch == "{":
            brace += 1
        elif ch == "}":
            brace = max(0, brace - 1)
        elif ch == "<":
            angle += 1
        elif ch == ">":
            angle = max(0, angle - 1)
        elif ch == sep and paren == 0 and bracket == 0 and brace == 0 and angle == 0:
            parts.append(s[start:i])
            start = i + 1
    parts.append(s[start:])
    return parts


def strip_outer_parens(s: str) -> str:
    s = s.strip()
    while len(s) >= 2 and s[0] == "(":
        close = match_close(s, 0)
        if close != len(s):
            break
        s = s[1:-1].strip()
    return s


def find_matching_paren_back(text: str, close_idx: int) -> int:
    """Given index of ')', return index of matching '(' or -1."""
    depth = 0
    for i in range(close_idx, -1, -1):
        if text[i] == ")":
            depth += 1
        elif text[i] == "(":
            depth -= 1
            if depth == 0:
                return i
    return -1


def parse_params(param_text: str) -> list:
    params = []
    for part in split_top_level(param_text, ","):
        p = part.strip()
        if not p or p in ("void", "..."):
            continue
        # strip default value at top level
        eq = None
        depth = 0
        for i, ch in enumerate(p):
            if ch in "(<[{":
                depth += 1
            elif ch in ")>]}":
                depth = max(0, depth - 1)
            elif ch == "=" and depth == 0:
                eq = i
                break
        if eq is not None:
            p = p[:eq].strip()
        m = re.search(r"([A-Za-z_]\w*)\s*(?:\[[^\]]*\])?\s*$", p)
        if not m:
            continue
        name = m.group(1)
        if name in DECL_KEYWORDS or name in CONTROL_KEYWORDS:
            continue
        type_text = p[:m.start()].strip()
        if not type_text:
            # e.g. "int" parsed as name in "void f(int)" -- skip unnamed
            continue
        is_pointer = "*" in type_text and "(*)" not in type_text
        is_int = bool(INT_WORD.search(type_text)) and not is_pointer
        params.append((name, type_text, is_pointer, is_int))
    return params


class CppFile:
    def __init__(self, root: str, rel: str):
        self.root = root
        self.rel = rel
        self.path = os.path.join(root, rel)
        with open(self.path, "r", encoding="utf-8", errors="replace") as f:
            self.text = f.read()
        self.clean = blank_comments_and_strings(self.text)
        self.line_starts = [0] + [m.end() for m in re.finditer("\n", self.text)]
        self.functions: list[Function] = []
        self.classes: list[ClassInfo] = []
        self.pointer_names: set[str] = set()
        self.pointer_names_global: set[str] = set()
        self.pointer_names_by_func: dict[int, set[str]] = collections.defaultdict(set)
        self.pointer_fields: set[str] = set()
        self.pointer_to_int_fields: set[str] = set()
        self.decl_positions: dict[str, list[tuple[int, str]]] = collections.defaultdict(list)
        self.int_fields: dict[str, list[int]] = collections.defaultdict(list)
        self.atomic_fields: set[str] = set()
        self.func_by_name: dict[str, list[Function]] = collections.defaultdict(list)
        self._sources_cache = None
        self._int_to_ptr_cache = None
        self._parse_structure()
        self._parse_functions()
        self.local_pointer_return_funcs = {f.short_name for f in self.functions if f.returns_pointer}
        self._collect_declarations()

    def get_pointer_to_int_casts(self, pointer_return_funcs: set[str]) -> list[SourceCast]:
        if self._sources_cache is None:
            self._sources_cache = extract_pointer_to_int_casts(self, pointer_return_funcs)
        return self._sources_cache

    def get_int_to_pointer_casts(self):
        if self._int_to_ptr_cache is None:
            self._int_to_ptr_cache = extract_int_to_pointer_casts(self)
        return self._int_to_ptr_cache



    def line_of(self, offset: int) -> int:
        return bisect.bisect_right(self.line_starts, offset)

    def line_text(self, line: int) -> str:
        a = self.line_starts[line - 1]
        b = self.line_starts[line] if line < len(self.line_starts) else len(self.text)
        return self.text[a:b].strip()

    def snippet(self, offset: int, limit: int = 120) -> str:
        line = self.line_of(offset)
        s = self.line_text(line)
        return s if len(s) <= limit else s[: limit - 3] + "..."

    def decl_kind_before(self, name: str, offset: int) -> Optional[str]:
        best_pos = -1
        best_kind = None
        for pos, kind in self.decl_positions.get(name, []):
            if pos <= offset and pos > best_pos:
                best_pos = pos
                best_kind = kind
        return best_kind

    def enclosing_function(self, offset: int) -> Optional[Function]:
        best = None
        for fn in self.functions:
            if fn.start < offset < fn.end:
                if best is None or (fn.end - fn.start) < (best.end - best.start):
                    best = fn
        return best

    def scope_function(self, offset: int) -> Optional[Function]:
        fn = self.enclosing_function(offset)
        if fn is not None:
            return fn
        # Also match the signature and constructor initializer list.
        best = None
        for f in self.functions:
            if f.sig_start <= offset < f.start:
                if best is None or (f.end - f.start) < (best.end - best.start):
                    best = f
        return best

    def enclosing_class(self, offset: int) -> Optional[ClassInfo]:
        best = None
        for cl in self.classes:
            if cl.start < offset < cl.end:
                if best is None or (cl.end - cl.start) < (best.end - best.start):
                    best = cl
        return best

    def stmt_bounds(self, offset: int) -> tuple[int, int]:
        start = 0
        for ch in (";", "{", "}"):
            p = self.clean.rfind(ch, 0, offset)
            if p >= 0 and p + 1 > start:
                start = p + 1
        end = len(self.clean)
        for ch in (";", "{", "}"):
            p = self.clean.find(ch, offset)
            if p >= 0 and p < end:
                end = p
        return start, end

    def _parse_structure(self) -> None:
        braces = {}
        stack = []
        for i, ch in enumerate(self.clean):
            if ch == "{":
                stack.append(i)
            elif ch == "}":
                if stack:
                    o = stack.pop()
                    braces[o] = i
        self.braces = braces
        for o, c in braces.items():
            # prefix since the previous statement/block delimiter
            ps = 0
            for ch in (";", "{", "}"):
                p = self.clean.rfind(ch, 0, o)
                if p + 1 > ps:
                    ps = p + 1
            prefix = self.clean[ps:o]
            if re.search(r"\b(?:class|struct|union)\b", prefix) and not re.search(r"\b(?:enum|namespace)\b", prefix):
                # try to get the class name
                head = re.split(r"[<{:]", prefix, maxsplit=1)[0]
                toks = re.findall(r"[A-Za-z_]\w*(?:::\w+)*", head)
                skip = {"class", "struct", "union", "final", "public", "private", "protected"}
                name = None
                for t in reversed(toks):
                    if t not in skip and not t.isupper():
                        name = t
                        break
                if name is not None:
                    self.classes.append(ClassInfo(name, o, c, self.line_of(o)))

    def _collect_declarations(self) -> None:
        # Line-based scanning is much faster than one large regex over the
        # whole file and is enough for Qt's declaration style.
        ptr_line_re = re.compile(
            r"(?P<type>[A-Za-z_]\w*(?:::\w+)*(?:\s*<[^;{}()]*>)?)"
            r"\s+(?:const\s+)?\*+\s*(?:const\s+)?(?P<name>[A-Za-z_]\w*)\b"
        )
        field_line_re = re.compile(
            rf"(?P<itype>std::atomic\s*<\s*{INT_TYPES}\s*>|"
            rf"std::atomic\s*<\s*(?:int|long|void\s*\*)\s*>|"
            rf"QAtomicInteger\s*<\s*{INT_TYPES}\s*>|"
            rf"QBasicAtomicInteger\s*<\s*{INT_TYPES}\s*>|"
            rf"{INT_TYPES})\s+(?P<name>[A-Za-z_]\w*)\b"
        )
        int_hint_re = re.compile(
            r"\b(?:quintptr|qintptr|uintptr_t|intptr_t|quint64|qint64|"
            r"uint64_t|int64_t|qptrdiff|std::atomic|QAtomicInteger|QBasicAtomicInteger)\b"
        )
        int_decl_re = re.compile(
            r"\b(?:quintptr|qintptr|uintptr_t|intptr_t|quint64|qint64|"
            r"uint64_t|int64_t|quint32|qint32|uint32_t|int32_t|uint|int|long|"
            r"qsizetype|qptrdiff|size_t)\b[ \t]+(?:const[ \t]+)?"
            r"(?P<name>[A-Za-z_]\w*)(?![ \t]*\()"
        )
        offset = 0
        for line in self.clean.split("\n"):
            if "*" in line:
                for m in ptr_line_re.finditer(line):
                    typ = m.group("type")
                    prefix = line[:m.start()].rstrip()
                    pch = prefix[-1] if prefix else ";"
                    if pch not in ";{}(,:" and not re.search(r"\b(?:const|volatile|unsigned|signed|struct)\s*$", prefix):
                        continue
                    base = typ.split("::")[-1]
                    if not (base in TYPE_LIKE or base[0].isupper() or base.startswith("Q") or base.endswith("_t")):
                        continue
                    name = m.group("name")
                    if name in DECL_KEYWORDS or name in CONTROL_KEYWORDS:
                        continue
                    if name in ("operator", "new", "delete", "sizeof"):
                        continue
                    rest = line[m.end():].lstrip()
                    if rest.startswith("("):
                        continue  # function returning a pointer, not a variable
                    self.pointer_names.add(name)
                    abspos = offset + m.start()
                    cl = self.enclosing_class(abspos)
                    fn = self.enclosing_function(abspos)
                    if fn is None:
                        sig_fns = [f for f in self.functions if f.sig_start <= abspos < f.start]
                        if sig_fns:
                            fn = min(sig_fns, key=lambda f: f.end - f.start)
                    in_sig = any(f.sig_start <= abspos < f.body_start for f in self.functions)
                    pre_text = line[:m.start()]
                    param_like = fn is None and pre_text.count("(") > pre_text.count(")")
                    if param_like:
                        # Prototype parameter (ends at ';') is not a global or
                        # field pointer.  A definition whose parser entry was
                        # missed (e.g. ctor after a macro) has '{' first.
                        line_end = offset + len(line)
                        semi = self.clean.find(";", line_end)
                        brace = self.clean.find("{", line_end)
                        if semi != -1 and (brace == -1 or semi < brace):
                            continue
                    if fn is not None:
                        self.pointer_names_by_func[fn.fid].add(name)
                    else:
                        self.pointer_names_global.add(name)
                    if cl and not fn and not in_sig and not param_like:
                        self.pointer_fields.add(name)
                    if bool(INT_WORD.search(typ)):
                        self.pointer_to_int_fields.add(name)
                    self.decl_positions[name].append((abspos, "ptr"))
            if int_hint_re.search(line) or "size_t" in line:
                for m in field_line_re.finditer(line):
                    name = m.group("name")
                    if name in DECL_KEYWORDS or name in CONTROL_KEYWORDS:
                        continue
                    prefix = line[:m.start()].rstrip()
                    pch = prefix[-1] if prefix else ";"
                    if pch in "(,":
                        continue  # function parameter, not a field
                    rest = line[m.end():].lstrip()
                    if rest.startswith(("(", ",", ")")):
                        continue  # method name / parameter
                    abspos = offset + m.start()
                    cl = self.enclosing_class(abspos)
                    fn = self.enclosing_function(abspos)
                    in_sig = any(f.sig_start <= abspos < f.body_start for f in self.functions)
                    if cl and not fn and not in_sig:
                        self.int_fields[name].append(self.line_of(abspos))
                        if "atomic" in m.group("itype") or "QAtomic" in m.group("itype"):
                            self.atomic_fields.add(name)
            for m in int_decl_re.finditer(line):
                name = m.group("name")
                if name in DECL_KEYWORDS or name in CONTROL_KEYWORDS:
                    continue
                self.decl_positions[name].append((offset + m.start(), "int"))
            offset += len(line) + 1

    def _parse_functions(self) -> None:
        class_opens = {c.start for c in self.classes}
        fid = 0
        for o, c in sorted(self.braces.items()):
            if o in class_opens:
                continue
            ps = 0
            for ch in (";", "{", "}"):
                p = self.clean.rfind(ch, 0, o)
                if p + 1 > ps:
                    ps = p + 1
            prefix = self.clean[ps:o]
            # don't treat nested control blocks / lambdas as functions
            stripped = prefix.strip()
            if not stripped or stripped.endswith("]"):
                continue
            if re.match(r"^(?:else\b|do\b|try\b|catch\b|switch\b|if\b|for\b|while\b|namespace\b|extern\s+\"|enum\b)", stripped):
                continue
            if re.search(r"\b(?:class|struct|union)\b", stripped) and not re.search(r"\)", stripped):
                continue
            # Need a '(' before '{'
            op = prefix.find("(")
            if op < 0:
                continue
            before = prefix[:op].rstrip()
            name = None
            m = re.search(r"([~A-Za-z_][\w:]*(?:::\w+)*)\s*$", before)
            if m:
                name = m.group(1)
                if name in CONTROL_KEYWORDS or name in ("sizeof", "alignof", "decltype"):
                    continue
                # skip something that looks like a macro call at file scope
                if name in DECL_KEYWORDS:
                    continue
            else:
                om = re.search(r"\boperator\s+(.+?)\s*$", before)
                if not om:
                    continue
                name = "operator " + re.sub(r"\s+", "", om.group(1))
            # find matching close paren for the parameter list
            cp = match_close(prefix, op)
            if cp < 0:
                continue
            after_params = prefix[cp:]
            # Reject a random call/initializer followed by a brace (e.g. macro block).
            if after_params and not re.match(
                r"^(?:\s*(?:const|volatile|noexcept(?:\s*\([^)]*\))?|override|final|"
                r"&&|&|->\s*[^{}]+|Q_DECL_[A-Z_]+|[A-Z_][A-Z0-9_]*\s*\([^()]*\)|"
                r":\s*[^{}]+))*\s*$",
                after_params,
            ):
                continue
            # Avoid variable declarations with parenthesized initializers.
            if re.search(r"\b(?:return|if|for|while|switch)\b", before):
                continue
            params = parse_params(prefix[op + 1:cp - 1])
            ret_text = before[:m.start()] if m else before
            returns_pointer = "*" in ret_text and "operator" not in name
            returns_integer = bool(INT_WORD.search(ret_text)) and not returns_pointer
            short = name.split("::")[-1]
            fn = Function(
                name=name,
                short_name=short,
                start=o,
                end=c,
                sig_start=ps,
                body_start=o,
                params=params,
                returns_pointer=returns_pointer,
                returns_integer=returns_integer,
                line=self.line_of(o),
                fid=fid,
            )
            fid += 1
            self.functions.append(fn)
            self.func_by_name[short].append(fn)

    def ident_words(self, s: str) -> set[str]:
        return set(re.findall(r"\b[A-Za-z_]\w*\b", s))


# ---------------------------------------------------------------------------
# Cast finding

TYPE_CAST_RE = re.compile(
    r"\b(?P<kind>reinterpret_cast|static_cast)\s*<\s*(?P<type>[^;{}()]+?)\s*>\s*\("
)
FUNC_INT_CAST_RE = re.compile(rf"(?<![\w:])(?P<type>{INT_TYPES})\s*\(")
C_INT_CAST_RE = re.compile(
    rf"\(\s*(?P<type>(?:const\s+|volatile\s+)*(?:{INT_TYPES}))\s*\)"
)
C_PTR_CAST_RE = re.compile(
    r"\(\s*(?P<type>(?:(?:const|volatile|unsigned|signed|struct)\s+)*"
    r"[A-Za-z_]\w*(?:::\w+)*(?:\s*<[^;{}()]*>)?(?:\s+(?:const|volatile))?\s*"
    r"\*+(?:\s*(?:const|volatile))?)\s*\)"
)


def type_is_int(t: str) -> bool:
    t = re.sub(r"\s+", " ", t.strip())
    t = re.sub(r"^(?:std::)+", "", t)
    return bool(INT_TYPE_EXACT.match(t))


def type_is_pointer(t: str) -> bool:
    t = t.strip()
    if "*" not in t:
        return False
    if "(*)" in t or "(*" in t or "(^" in t:
        return False
    return True


def looks_like_type_name(token: str) -> bool:
    base = token.split("::")[-1]
    return (
        base in TYPE_LIKE
        or base[0].isupper()
        or base.startswith("Q")
        or base.endswith("_t")
    )


def unary_operand_end(text: str, pos: int) -> int:
    """Return end of a unary expression starting at pos (for C-style casts)."""
    n = len(text)
    i = pos
    while i < n and text[i].isspace():
        i += 1
    if i >= n:
        return i
    if text[i] == "(":
        e = match_close(text, i)
        return e if e > 0 else i + 1
    depth = 0
    while i < n:
        ch = text[i]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            if depth == 0:
                break
            depth -= 1
        elif depth == 0 and ch in ",;=+-*/%<>!&|?:":
            # allow -> and :: and ++/-- in operand? keep simple
            if ch == "-" and i + 1 < n and text[i + 1] == ">":
                i += 2
                continue
            if ch == ":" and i + 1 < n and text[i + 1] == ":":
                i += 2
                continue
            break
        i += 1
    return i


def is_address_of_expr(expr: str) -> bool:
    e = expr.strip()
    return bool(re.match(r"^&\s*[A-Za-z_]", e)) and "->" not in e and "(" not in e.split("&", 1)[1]


def looks_like_pointer_source(expr: str, cf: CppFile, pointer_return_funcs: set[str],
                              offset: int = -1) -> bool:
    e = strip_outer_parens(expr)
    fn = cf.scope_function(offset) if offset >= 0 else None
    allowed_ptr_names = cf.pointer_names_global | (
        cf.pointer_names_by_func.get(fn.fid, set()) if fn is not None else set()
    )
    if not e:
        return False
    if re.match(r"^(?:nullptr|NULL|0|0u|0U|false|true|\d+[uUlL]*)$", e):
        return False
    if "nullptr" in e and not re.search(r"\b(?:reinterpret_cast|static_cast)\s*<[^>]*\*>", e):
        return False
    # A cast of a pointer type is a pointer expression.
    if re.search(r"\b(?:reinterpret_cast|static_cast|const_cast)\s*<[^;{}()]*\*>", e):
        return True
    # Address-of is a pointer expression.
    if is_address_of_expr(e):
        return True
    # Dereferenced/subscripted values are usually data, not the pointer itself.
    if ("[" in e or re.match(r"^\*\s*[A-Za-z_(]", e)) and not re.search(r"&\s*[A-Za-z_]", e):
        return False
    # Member access: only treat as pointer when the member is pointer-like/known.
    if "->" in e or "." in e:
        m = re.search(r"(?:->|\.)\s*([A-Za-z_]\w*)\s*(\(\))?\s*$", e)
        if m:
            member = m.group(1)
            if m.group(2):
                # A member call returns a pointer only for pointer-returning
                # helpers defined in this file or pointer-like accessor names.
                # Do not treat every method call (e.g. width().size()) as a pointer.
                if member in cf.local_pointer_return_funcs or member in (
                    "data", "constData", "rawData", "get", "ptr", "pointer",
                    "nativeHandle", "handle",
                ):
                    return True
                return False
            if member in cf.pointer_fields:
                return True
            return False
        # member expression could still be nested pointer arithmetic; check idents below
    words = cf.ident_words(e)
    if "this" in words:
        return True
    ptr_words = {w for w in (words & allowed_ptr_names) if cf.decl_kind_before(w, offset) != "int"}
    if ptr_words:
        return True
    # Function call returning a pointer (defined in this file or known allocators).
    for m in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", e):
        nm = m.group(1)
        if nm in cf.local_pointer_return_funcs or nm in (
            "malloc", "calloc", "realloc", "memchr", "memrchr", "getenv",
            "strerror", "dlopen", "dlsym",
        ):
            return True
    return False


def extract_pointer_to_int_casts(cf: CppFile, pointer_return_funcs: set[str]) -> list[SourceCast]:
    out = []
    seen = set()
    for m in TYPE_CAST_RE.finditer(cf.clean):
        typ = m.group("type")
        if not type_is_int(typ):
            continue
        op = m.end() - 1
        close = match_close(cf.clean, op)
        if close < 0:
            continue
        arg = cf.clean[op + 1:close - 1]
        if not looks_like_pointer_source(arg, cf, pointer_return_funcs, m.start()):
            continue
        key = (m.start(), close)
        if key in seen:
            continue
        seen.add(key)
        out.append(SourceCast(m.start(), close, cf.line_of(m.start()), arg.strip(), "cast"))
    # Functional casts: quintptr(expr), uintptr_t(expr)
    for m in FUNC_INT_CAST_RE.finditer(cf.clean):
        typ = m.group("type")
        start = m.start()
        prefix = cf.clean[max(0, start - 80):start]
        if re.search(r"(?:reinterpret_cast|static_cast)\s*<\s*$", prefix):
            continue
        op = m.end() - 1
        close = match_close(cf.clean, op)
        if close < 0:
            continue
        arg = cf.clean[op + 1:close - 1]
        if not looks_like_pointer_source(arg, cf, pointer_return_funcs, start):
            continue
        key = (start, close)
        if key in seen:
            continue
        seen.add(key)
        out.append(SourceCast(start, close, cf.line_of(start), arg.strip(), "functional"))
    # C-style casts: (quintptr)(expr), (uintptr_t)expr
    for m in C_INT_CAST_RE.finditer(cf.clean):
        start = m.start()
        pre = cf.clean[:start].rstrip()
        if pre.endswith(")"):
            continue
        pm = re.search(r"([A-Za-z_]\w*)\s*$", pre)
        if pm and pm.group(1) not in ("return", "co_return", "case", "else", "throw"):
            continue
        e = m.end()
        while e < len(cf.clean) and cf.clean[e].isspace():
            e += 1
        if e < len(cf.clean) and cf.clean[e] == "(":
            close = match_close(cf.clean, e)
            if close < 0:
                continue
            arg = cf.clean[e + 1:close - 1]
            end = close
        else:
            end = unary_operand_end(cf.clean, e)
            arg = cf.clean[e:end]
        if not looks_like_pointer_source(arg, cf, pointer_return_funcs, start):
            continue
        key = (start, end)
        if key in seen:
            continue
        seen.add(key)
        out.append(SourceCast(start, end, cf.line_of(start), arg.strip(), "cstyle"))
    out.sort(key=lambda c: c.start)
    return out


def extract_int_to_pointer_casts(cf: CppFile) -> list[tuple[int, int, str, str, str]]:
    """Return (start, end, type, arg, style) for casts to pointer types."""
    out = []
    for m in TYPE_CAST_RE.finditer(cf.clean):
        typ = m.group("type")
        if not type_is_pointer(typ):
            continue
        op = m.end() - 1
        close = match_close(cf.clean, op)
        if close < 0:
            continue
        arg = cf.clean[op + 1:close - 1]
        out.append((m.start(), close, typ.strip(), arg.strip(), m.group("kind")))
    # C-style casts
    for m in C_PTR_CAST_RE.finditer(cf.clean):
        pre = cf.clean[:m.start()].rstrip()
        if pre.endswith(")"):
            continue
        pm = re.search(r"([A-Za-z_]\w*)\s*$", pre)
        if pm and pm.group(1) not in ("return", "co_return", "case", "else", "throw"):
            continue
        typ = m.group("type").strip()
        if not type_is_pointer(typ):
            continue
        # type token sanity
        toks = re.findall(r"[A-Za-z_]\w*(?:::\w+)*", typ)
        toks = [t for t in toks if t not in ("const", "volatile", "unsigned", "signed", "struct")]
        if not toks or not looks_like_type_name(toks[0]):
            continue
        e = m.end()
        while e < len(cf.clean) and cf.clean[e].isspace():
            e += 1
        if e < len(cf.clean) and cf.clean[e] == "(":
            close = match_close(cf.clean, e)
            if close < 0:
                continue
            arg = cf.clean[e + 1:close - 1]
            end = close
        else:
            end = unary_operand_end(cf.clean, e)
            arg = cf.clean[e:end]
        if not arg.strip():
            continue
        out.append((m.start(), end, typ, arg.strip(), "c-style"))
    # dedupe overlaps
    out.sort(key=lambda x: x[0])
    dedup = []
    last_start = -1
    for x in out:
        if x[0] == last_start:
            continue
        dedup.append(x)
        last_start = x[0]
    return dedup


# ---------------------------------------------------------------------------
# Per-file taint analysis

def find_assignment_lhs(stmt: str, cast_pos: int):
    """Find (lhs, op_pos) for an assignment whose RHS contains cast_pos."""
    # Find the last assignment operator before the cast.  This also catches
    # if/while/for initializers such as `if (auto p = cast)`.
    i = 0
    n = min(cast_pos, len(stmt))
    candidates = []
    while i < n:
        ch = stmt[i]
        two = stmt[i:i + 2]
        if ch == "=" and two not in ("==", "=>"):
            prev = stmt[i - 1] if i > 0 else ""
            nxt = stmt[i + 1] if i + 1 < len(stmt) else ""
            if prev not in "<>!=" and nxt != "=":
                j = i
                if prev in "+-*/%&|^":
                    j = i - 1
                candidates.append((j, i + 1))
        elif two in ("|=", "&=", "+=", "-=", "^="):
            candidates.append((i, i + 2))
        i += 1
    if not candidates:
        return None, None
    a, b = candidates[-1]
    return stmt[:a].strip(), a


def find_ctor_init_target(stmt: str, cast_pos: int) -> Optional[str]:
    """For a constructor member initializer `: field(cast)`, return field."""
    # Walk enclosing calls before cast_pos; require the call to be at paren depth 0
    # and immediately preceded by ':' or ',' (member-init list).
    depth = 0
    enclosing = []
    for i, ch in enumerate(stmt[:cast_pos]):
        if ch == "(":
            d_before = depth
            depth += 1
            # identifier before this '('
            m = re.search(r"([A-Za-z_]\w*)\s*$", stmt[:i])
            if m:
                enclosing.append((m.group(1), i, d_before))
        elif ch == ")":
            depth = max(0, depth - 1)
    # innermost enclosing call that starts at depth 0
    for name, opp, d in reversed(enclosing):
        if d != 0:
            continue
        before = stmt[:opp].rstrip()
        # Member initializer is `: name(` or `, name(`.
        m = re.search(r"(?::|,)\s*([A-Za-z_]\w*)\s*$", before)
        if m:
            return m.group(1)
    return None


def target_from_lhs(lhs: str) -> Optional[str]:
    if not lhs:
        return None
    # strip leading control/if init bits, take last identifier on lhs
    m = re.search(r"([A-Za-z_]\w*)\s*$", lhs)
    if not m:
        return None
    return m.group(1)


def assignment_lhs_info(lhs: str) -> tuple[Optional[str], bool, bool]:
    """Return (name, is_member, is_deref)."""
    is_member = "->" in lhs or "." in lhs
    is_deref = bool(re.match(r"^\s*\*", lhs))
    # handle `x->field`, `obj.field`, `quintptr *d`, `auto &d`, `void *p`
    m = re.findall(r"[A-Za-z_]\w*", lhs)
    if not m:
        return None, is_member, is_deref
    return m[-1], is_member, is_deref


class FileState:
    def __init__(self, cf: CppFile):
        self.cf = cf
        self.sources: list[SourceCast] = []
        self.origins: dict[int, Origin] = {}
        self.local_taint: dict[int, dict[str, set[int]]] = collections.defaultdict(
            lambda: collections.defaultdict(set)
        )
        self.global_taint: dict[str, set[int]] = collections.defaultdict(set)
        self.field_taint: dict[str, set[int]] = collections.defaultdict(set)
        self.return_taint: dict[str, set[int]] = collections.defaultdict(set)
        self.param_taint: dict[int, dict[int, set[int]]] = collections.defaultdict(
            lambda: collections.defaultdict(set)
        )
        self.pointer_vars: set[int] = set()  # not used; placeholder
        self.assigned_pointer_names: set[str] = set()
        self.int_to_ptr = None
        self.tainted_return_names: set[str] = set()

    def add_origin(self, line, expr, how, target, target_kind) -> int:
        oid = len(self.origins)
        self.origins[oid] = Origin(oid, line, expr, how, target, target_kind)
        return oid

    def field_origin_ids(self, name: str, globals_) -> set[int]:
        ids = set(self.field_taint.get(name, set()))
        if name in self.cf.int_fields or name in self.cf.pointer_fields:
            ids |= globals_.field_taint.get(name, set())
        return ids

    def local_origin_ids(self, fn: Optional[Function], name: str, globals_) -> set[int]:
        if fn is None:
            return set(self.local_taint.get(-1, {}).get(name, set()))
        return set(self.local_taint.get(fn.fid, {}).get(name, set()))

    def taint_ids_for_expr(self, expr: str, fn: Optional[Function], globals_, block_pointer_expr: bool = False) -> set[int]:
        ids = set()
        e = strip_outer_parens(expr)
        if not e:
            return ids
        # Direct nested pointer-to-int cast in the expression.
        for sc in self.sources:
            if sc.start <= expr.find(expr) and False:
                pass
        # caller adds direct source ids itself via position; identifier flow below
        words = self.cf.ident_words(e)
        if block_pointer_expr:
            # If the expression is just a pointer variable, do not treat a
            # same-named tainted integer from elsewhere as int taint.
            simple = re.match(r"^([A-Za-z_]\w*)$", e)
            if simple and simple.group(1) in self.cf.pointer_names:
                return ids
            if "&" in e and re.match(r"^&\s*[A-Za-z_]\w*$", e):
                # address of a field/variable is a real pointer, not an
                # integer value recovered from pointer bits
                return ids
        for w in words:
            ids |= self.local_origin_ids(fn, w, globals_)
            ids |= self.field_origin_ids(w, globals_)
            if w in globals_.field_taint:
                ids |= globals_.field_taint[w]
        # Tainted-return function calls in the expression.
        for m in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", e):
            nm = m.group(1)
            if nm in self.return_taint:
                ids |= self.return_taint[nm]
            if nm in globals_.return_taint:
                # Only propagate global helper names if this file also uses
                # them on a value that could be pointer-derived; this is
                # refined by the caller/field checks.
                ids |= globals_.return_taint[nm]
        return ids


# We keep a module-level scan context to wire the two-pass fixed point.
@dataclass
class GlobalState:
    field_taint: dict[str, set[int]] = field(default_factory=lambda: collections.defaultdict(set))
    field_origin_lines: dict[str, set[tuple[str, int, str]]] = field(default_factory=lambda: collections.defaultdict(set))
    return_taint: dict[str, set[int]] = field(default_factory=lambda: collections.defaultdict(set))
    return_origin_lines: dict[str, set[tuple[str, int, str]]] = field(default_factory=lambda: collections.defaultdict(set))


def analyze_file(
    cf: CppFile,
    globals_: GlobalState,
    pointer_return_funcs: set[str],
    collect_globals: Optional[GlobalState] = None,
    seed_only: bool = False,
) -> FileState:
    st = FileState(cf)
    sources = cf.get_pointer_to_int_casts(pointer_return_funcs)
    st.sources = sources

    # --- seed pointer-to-int sources ---
    for sc in sources:
        stmt_start, stmt_end = cf.stmt_bounds(sc.start)
        stmt = cf.clean[stmt_start:stmt_end]
        rel = sc.start - stmt_start
        fn = cf.scope_function(sc.start)
        line = sc.line

        # return statement -> tainted pointer-sized integer-returning function
        if re.match(r"^\s*return\b", stmt):
            if fn is not None and fn.returns_integer:
                oid = st.add_origin(line, sc.expr, "pointer-to-int " + sc.style, fn.short_name, "return")
                st.return_taint[fn.short_name].add(oid)
                st.tainted_return_names.add(fn.short_name)
                if collect_globals is not None:
                    collect_globals.return_taint[fn.short_name].add(1)
                    collect_globals.return_origin_lines[fn.short_name].add((cf.rel, line, sc.expr[:80]))
                sc.target_kind = "return"
                sc.target_func = fn
            continue

        lhs, op_pos = find_assignment_lhs(stmt, rel)
        ctor_target = find_ctor_init_target(stmt, rel)
        target = None
        is_member = False
        is_deref = False
        kind = None
        if ctor_target is not None:
            # A cast inside `: field(cast)` is not an assignment; default
            # arguments in the constructor signature can contain '='.
            target = ctor_target
            is_member = True
            kind = "field"
        elif lhs is not None:
            target, is_member, is_deref = assignment_lhs_info(lhs)
            if target:
                if is_member or is_deref or (target in cf.int_fields) or (target in cf.pointer_to_int_fields):
                    kind = "field"
                else:
                    scope_ptr = set(cf.pointer_names_global)
                    if fn is not None:
                        scope_ptr |= cf.pointer_names_by_func.get(fn.fid, set())
                    if target in scope_ptr:
                        # e.g. `void *p = ...` isn't an int cast target
                        kind = "pointer-var"
                    else:
                        kind = "local"
        if target is None:
            target = find_ctor_init_target(stmt, rel)
            if target:
                kind = "field" if (target in cf.int_fields) else "local"
        if target is None:
            continue
        if kind == "pointer-var":
            continue
        sc.target = target
        sc.target_kind = kind
        sc.target_func = fn
        how = f"pointer-to-int {sc.style}"
        oid = st.add_origin(line, sc.expr, how, target, kind)
        sc.origin_id = oid
        if kind == "field":
            st.field_taint[target].add(oid)
            if collect_globals is not None:
                collect_globals.field_taint[target].add(1)
                collect_globals.field_origin_lines[target].add((cf.rel, line, sc.expr[:80]))
        elif kind == "local":
            key = fn.fid if fn else -1
            st.local_taint[key][target].add(oid)
        else:
            st.global_taint[target].add(oid)

    if seed_only:
        return st

    # pull cross-file field taint into this file for fields that are integer
    # fields or pointer-to-integer storage declared here
    for name in list(cf.int_fields) + list(cf.pointer_to_int_fields):
        if name in globals_.field_taint:
            # Use a synthetic origin carrying the external source lines.
            for (ofile, oline, oexpr) in globals_.field_origin_lines.get(name, set()):
                oid = st.add_origin(oline, oexpr, f"cross-file pointer-to-int ({ofile})", name, "field")
                st.field_taint[name].add(oid)
    # Seed return-taint from cross-file helpers only when this file calls them.
    for nm, lines in list(globals_.return_origin_lines.items()):
        if nm not in cf.clean or not re.search(rf"\b{re.escape(nm)}\s*\(", cf.clean):
            continue
        for (ofile, oline, oexpr) in lines:
            oid = st.add_origin(oline, oexpr, f"cross-file pointer-to-int return in {ofile}", nm, "return")
            st.return_taint[nm].add(oid)

    has_taint = bool(
        st.field_taint
        or any(st.local_taint.values())
        or st.return_taint
        or st.param_taint
        or st.sources
    )
    if not has_taint:
        return st

    # --- fixed point: propagate taint through assignments, returns, params ---
    # Assignment statements are split on ';'.  This is intentionally simple but
    # captures Qt's assignment/declaration style.
    statements = []
    pos = 0
    for m in re.finditer(r"[;]", cf.clean):
        statements.append((pos, m.start()))
        pos = m.end()
    statements.append((pos, len(cf.clean)))

    def stmt_fn(off):
        return cf.enclosing_function(off)

    # parse assignment rules once (lhs name, rhs text, fn, line, lhs contains star?)
    rules = []
    for a, b in statements:
        s = cf.clean[a:b]
        if not s.strip() or "=" not in s:
            continue
        # find a top-level-ish assignment operator; simple split at first standalone =
        # or compound op.
        m = re.search(r"(?<![=!<>])(?P<op>\|=|&=|\+=|-=|\^=|=)(?!=)", s)
        if not m:
            continue
        lhs = s[:m.start()]
        rhs = s[m.end():]
        name, is_member, is_deref = assignment_lhs_info(lhs)
        if not name or name in CONTROL_KEYWORDS:
            continue
        # skip == inside conditions picked wrongly
        fn = stmt_fn(a + m.start())
        rhs_words = cf.ident_words(rhs)
        rhs_calls = [cm.group(1) for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", rhs)]
        rules.append((a, lhs, name, rhs, fn, is_member, is_deref, s.strip(), rhs_words, rhs_calls))

    # Constructor member initializers: `: field(expr)` / `, field(expr)`.
    for fn in cf.functions:
        prefix = cf.clean[fn.sig_start:fn.start]
        op = prefix.find("(")
        if op < 0:
            continue
        cp = match_close(prefix, op)
        if cp < 0:
            continue
        tail = prefix[cp:]
        colon = tail.find(":")
        if colon < 0:
            continue
        init = tail[colon + 1:]
        for part in split_top_level(init, ","):
            m = re.match(r"\s*([A-Za-z_]\w*)\s*([({])", part)
            if not m:
                continue
            name = m.group(1)
            if name in CONTROL_KEYWORDS or name in DECL_KEYWORDS:
                continue
            oi = m.end() - 1
            cl = match_close(part, oi)
            if cl < 0:
                continue
            rhs = part[oi + 1:cl - 1]
            words = cf.ident_words(rhs)
            calls = [cm.group(1) for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", rhs)]
            rules.append((fn.start, name, name, rhs, fn, True, False, part.strip(), words, calls))

    # Pointer variables assigned from an int-to-pointer cast should not become
    # integer-tainted themselves.
    if st.int_to_ptr is None:
        st.int_to_ptr = cf.get_int_to_pointer_casts()
    for (start, end, typ, arg, style) in st.int_to_ptr:
        stmt_start, stmt_end = cf.stmt_bounds(start)
        stmt = cf.clean[stmt_start:stmt_end]
        rel = start - stmt_start
        lhs, _ = find_assignment_lhs(stmt, rel)
        if lhs:
            name, _, _ = assignment_lhs_info(lhs)
            if name:
                st.assigned_pointer_names.add(name)

    # Precompute return and call sites so the fixed point does not rescan
    # whole functions on every round.
    return_sites = []
    for fn in cf.functions:
        if not fn.returns_integer:
            continue
        body = cf.clean[fn.start:fn.end]
        for m in re.finditer(r"\breturn\b([^;]*);", body):
            expr = m.group(1)
            rwords = cf.ident_words(expr)
            rcalls = [cm.group(1) for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", expr)]
            return_sites.append((fn, expr, rwords, rcalls))

    name_to_fns = collections.defaultdict(list)
    for fn in cf.functions:
        if not fn.params:
            continue
        if any(p[3] or re.search(rf"\b(?:{INT_TYPES}|auto)\b", p[1]) for p in fn.params):
            name_to_fns[fn.short_name].append(fn)
    call_sites = []
    if name_to_fns:
        call_re = re.compile(r"\b([A-Za-z_]\w*)\s*\(")
        for m in call_re.finditer(cf.clean):
            nm = m.group(1)
            fns = name_to_fns.get(nm)
            if not fns:
                continue
            pos = m.start()
            if any(f.sig_start <= pos < f.body_start for f in fns):
                continue  # definition signature
            op = m.end() - 1
            close = match_close(cf.clean, op)
            if close < 0:
                continue
            raw_args = split_top_level(cf.clean[op + 1:close - 1], ",")
            arg_infos = []
            for arg in raw_args:
                awords = cf.ident_words(arg)
                acalls = [cm.group(1) for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", arg)]
                arg_infos.append((awords, acalls))
            call_fn = cf.enclosing_function(pos)
            call_sites.append((fns, arg_infos, call_fn))

    changed = True
    rounds = 0
    while changed and rounds < 12:
        changed = False
        rounds += 1
        # propagate assignments
        for (start, lhs, name, rhs, fn, is_member, is_deref, stxt, words, rhs_calls) in rules:
            is_storage_field = is_member or is_deref or name in cf.int_fields or name in cf.pointer_to_int_fields
            if not is_storage_field:
                if name in st.assigned_pointer_names or name in cf.pointer_names_global:
                    continue
                if fn is not None and name in cf.pointer_names_by_func.get(fn.fid, ()):
                    continue
            key = fn.fid if fn else -1
            loc_map = st.local_taint.get(key, {}) if fn else {}
            ptaint = st.param_taint.get(fn.fid) if fn else None
            if words.isdisjoint(st.field_taint) and words.isdisjoint(loc_map):
                if not ptaint or not any(pi < len(fn.params) and fn.params[pi][0] in words for pi in ptaint):
                    if not any(nm in st.return_taint for nm in rhs_calls):
                        continue
            ids = set()
            for w in words:
                if fn:
                    ids |= st.local_taint.get(key, {}).get(w, set())
                if w in st.field_taint:
                    ids |= st.field_taint[w]
                if w in globals_.field_taint:
                    ids |= st.field_taint.get(w, set())
            for nm in rhs_calls:
                if nm in st.return_taint:
                    ids |= st.return_taint[nm]
            # Params tainted in this function
            if fn:
                for pi, pids in st.param_taint.get(fn.fid, {}).items():
                    if pi < len(fn.params) and fn.params[pi][0] in words:
                        ids |= pids
            if not ids:
                continue
            if is_storage_field:
                dst = st.field_taint[name]
                kind = "field"
            else:
                dst = st.local_taint[key][name]
                kind = "local"
            before = len(dst)
            dst |= ids
            if len(dst) != before:
                changed = True
                if collect_globals is not None and kind == "field":
                    collect_globals.field_taint[name].add(1)

        # return propagation
        for fn, expr, rwords, rcalls in return_sites:
            ids = set()
            for w in rwords:
                ids |= st.local_taint.get(fn.fid, {}).get(w, set())
                if w in st.field_taint:
                    ids |= st.field_taint[w]
            for pi, pids in st.param_taint.get(fn.fid, {}).items():
                if pi < len(fn.params) and fn.params[pi][0] in rwords:
                    ids |= pids
            for nm in rcalls:
                if nm in st.return_taint:
                    ids |= st.return_taint[nm]
            if ids:
                dst = st.return_taint[fn.short_name]
                before = len(dst)
                dst |= ids
                if len(dst) != before:
                    changed = True
                    if collect_globals is not None:
                        collect_globals.return_taint[fn.short_name].add(1)
                        collect_globals.return_origin_lines[fn.short_name].add((cf.rel, fn.line, expr.strip()[:80]))

        # propagate tainted arguments to function parameters (same file)
        for fns, arg_infos, call_fn in call_sites:
            for fn in fns:
                for i, (words, acalls) in enumerate(arg_infos):
                    if i >= len(fn.params):
                        break
                    pname = fn.params[i][0]
                    if not fn.params[i][3] and not (cf.int_fields and pname in cf.int_fields):
                        if not re.search(rf"\b(?:{INT_TYPES}|auto)\b", fn.params[i][1]):
                            continue
                    ids = set()
                    for w in words:
                        if call_fn:
                            ids |= st.local_taint.get(call_fn.fid, {}).get(w, set())
                        if w in st.field_taint:
                            ids |= st.field_taint[w]
                        if w in globals_.field_taint:
                            ids |= st.field_taint.get(w, set())
                    for nm in acalls:
                        if nm in st.return_taint:
                            ids |= st.return_taint[nm]
                    if ids:
                        dst = st.param_taint[fn.fid][i]
                        before = len(dst)
                        dst |= ids
                        if len(dst) != before:
                            changed = True

    return st


def build_ptr_cast_taint(st: FileState, globals_: GlobalState, cast_arg: str, direct_start: int, direct_end: int, fn: Optional[Function]) -> tuple[bool, set[int], str]:
    """Return (is_tainted, origin ids, source description) for a pointer cast arg."""
    cf = st.cf
    arg = strip_outer_parens(cast_arg)
    if not arg:
        return False, set(), ""
    ids = set()
    how_parts = []
    # direct pointer-to-int cast inside this same argument expression
    for sc in st.sources:
        if direct_start <= sc.start and sc.end <= direct_end:
            ids.add(sc.origin_id if sc.origin_id >= 0 else -2)
            how_parts.append(f"inline {sc.style} cast line {sc.line}")
    # Exclude a plain address-of variable (pointer to integer storage).
    if arg.lstrip().startswith("&") and not ids:
        # Address of a field/variable is a real pointer to integer storage,
        # not an integer recovered from pointer bits.
        return False, set(), ""
    # Simple pointer variable should never be treated as a tainted integer.
    scope_ptr = set(cf.pointer_names_global)
    if fn is not None:
        scope_ptr |= cf.pointer_names_by_func.get(fn.fid, set())
    if not ids:
        # Pointer arithmetic rooted at a real pointer variable is not an
        # integer-to-pointer round trip, even when the offset is tainted.
        mptr = re.match(r"^\s*([A-Za-z_]\w*)\s*(?:[+\[]|-(?!>))", arg)
        if mptr and mptr.group(1) in scope_ptr and cf.decl_kind_before(mptr.group(1), direct_start) != "int":
            rootw = mptr.group(1)
            rootloc = st.local_taint.get(fn.fid if fn else -1, {}).get(rootw, set())
            if not rootloc and rootw not in st.field_taint:
                return False, set(), ""
    simple = re.match(r"^([A-Za-z_]\w*)$", arg)
    if simple and simple.group(1) in scope_ptr:
        # unless the pointer name was explicitly tainted as integer in this function
        loc = st.local_taint.get(fn.fid if fn else -1, {}).get(simple.group(1), set())
        if not loc:
            return False, set(), ""
    # member pointer field e.g. obj.ptr (not a tagged integer field)
    mfield = re.match(r"^[A-Za-z_]\w*(?:->|\.)\s*([A-Za-z_]\w*)$", arg)
    if mfield and mfield.group(1) in cf.pointer_fields and not st.field_taint.get(mfield.group(1)):
        return False, set(), ""

    # Words in expression: local/field/parameter taint.
    words = cf.ident_words(arg)
    for w in words:
        loc = st.local_taint.get(fn.fid if fn else -1, {}).get(w, set())
        if loc:
            ids |= loc
        if w in st.field_taint:
            ids |= st.field_taint[w]
    if fn is not None:
        for pi, pids in st.param_taint.get(fn.fid, {}).items():
            if pi < len(fn.params) and fn.params[pi][0] in words:
                ids |= pids
    # tainted-return helpers called in the expression
    for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", arg):
        nm = cm.group(1)
        if nm in st.return_taint:
            ids |= st.return_taint[nm]
            how_parts.append(f"tainted-return {nm}")
    # If the only taint is a generic name equal to a pointer word, likely false.
    if not ids:
        return False, set(), ""
    return True, ids, "; ".join(how_parts)


def classify_roundtrip_use(
    cf: CppFile,
    start: int,
    end: int,
    fn: Optional[Function],
    st: FileState,
) -> tuple[str, str, str]:
    """Return (status, deref_at, detail)."""
    line = cf.line_of(start)
    # direct deref: *cast, cast->x, cast[x]
    after = cf.clean[end:end + 80].lstrip()
    if after.startswith("->") or after.startswith("["):
        return "deref-direct", f"{cf.rel}:{line}", "cast result used with -> or []"
    before = cf.clean[:start].rstrip()
    if before.endswith("*"):
        p = before[:-1].rstrip()
        if not p or p[-1] in ";{}(,=?:+-/|&!<>\n":
            return "deref-direct", f"{cf.rel}:{line}", "cast result used with unary *"
    # Handle parenthesized cast followed by ->, e.g. (T*)(x)->y
    close_parens = 0
    tmp = cf.clean[end:end + 120]
    j = 0
    while j < len(tmp) and tmp[j] in " \t\r\n)":
        if tmp[j] == ")":
            close_parens += 1
        j += 1
    if close_parens and (tmp[j:].startswith("->") or tmp[j:].startswith("[")):
        return "deref-direct", f"{cf.rel}:{line}", "cast result used with -> or []"

    stmt_start, stmt_end = cf.stmt_bounds(start)
    stmt = cf.clean[stmt_start:stmt_end]
    rel = start - stmt_start
    before_stmt = stmt[:rel].strip()
    after_stmt = stmt[end - stmt_start:].strip()

    # return statement -> returned pointer
    if re.match(r"^return\b", before_stmt) or re.search(r"\breturn\s*$", before_stmt):
        fname = fn.short_name if fn else "<global>"
        return "returned-pointer", "", f"returned from {fname}"

    lhs, _ = find_assignment_lhs(stmt, rel)
    if lhs:
        var, is_member, is_deref = assignment_lhs_info(lhs)
        if var and not is_member:
            # pointer variable assigned from the cast
            body_start = fn.start if fn else max(0, stmt_start)
            body_end = fn.end if fn else stmt_end
            tail = cf.clean[end:body_end]
            # find deref of var in the rest of the function
            pats = [
                rf"\b{re.escape(var)}\s*(?:->|\[)",
                rf"(?<![\w)\]])\*\s*{re.escape(var)}\b",
                rf"\bdelete\s*(?:\[\s*\])?\s*{re.escape(var)}\b",
            ]
            deriv = []
            for pat in pats:
                for dm in re.finditer(pat, tail):
                    # avoid matching a declaration like `*var` in a type? simple guard
                    deriv.append(dm)
                    break
            if deriv:
                dm = deriv[0]
                dl = cf.line_of(end + dm.start())
                return "deref-local", f"{cf.rel}:{dl}", f"pointer local {var} dereferenced"
            # maybe returned
            if re.search(rf"\breturn\s+{re.escape(var)}\s*;", tail):
                return "returned-local", "", f"pointer local {var} returned"
            if is_member:
                return "stored-pointer", "", f"stored into {lhs.strip()[:40]}"
            return "stored-pointer", "", f"stored into pointer local {var}"
        if is_member:
            return "stored-pointer", "", f"stored into {lhs.strip()[:40]}"
    # passed as argument?
    # find innermost unclosed '(' before cast
    depth = 0
    callee = None
    for i in range(rel - 1, -1, -1):
        ch = stmt[i]
        if ch == ")":
            depth += 1
        elif ch == "(":
            if depth == 0:
                mm = re.search(r"([A-Za-z_]\w*)\s*$", stmt[:i])
                if mm:
                    callee = mm.group(1)
                break
            depth -= 1
    if callee:
        return "passed-pointer", "", f"passed to {callee}()"
    return "unproven", "", "no dereference found in same function"


def cross_file_deref_evidence(
    name: str,
    cf_by_rel: dict[str, CppFile],
    exclude_rel: str,
    limit: int = 3,
) -> list[str]:
    hits = []
    pat = re.compile(rf"\b{re.escape(name)}\s*\(")
    for rel, cf in cf_by_rel.items():
        text = cf.clean
        for m in pat.finditer(text):
            op = m.end() - 1
            close = match_close(text, op)
            if close < 0:
                continue
            after = text[close:close + 80].lstrip()
            # skip definition signature if followed by '{' or 'const...{'
            # direct use
            if after.startswith("->") or after.startswith("["):
                hits.append(f"{rel}:{cf.line_of(close)}")
            else:
                # outer parentheses/casts then -> or []
                p = close
                while p < len(text) and text[p] in " \t\r\n)":
                    p += 1
                if text[p:p + 2] == "->" or text[p:p + 1] == "[":
                    hits.append(f"{rel}:{cf.line_of(close)}")
            before = text[max(0, m.start() - 3):m.start()].rstrip()
            if before.endswith("*") and (len(before) < 2 or before[-2] not in "/*"):
                hits.append(f"{rel}:{cf.line_of(m.start())}")
            if len(hits) >= limit:
                return hits
    return hits


def file_list(root: str, include_3rdparty: bool) -> list[str]:
    try:
        out = subprocess.run(
            ["git", "-C", root, "ls-files", "src/*"],
            capture_output=True, text=True, check=True,
        ).stdout.splitlines()
    except Exception:
        out = []
        for base, _dirs, files in os.walk(os.path.join(root, "src")):
            for f in files:
                out.append(os.path.relpath(os.path.join(base, f), root))
    files = []
    for rel in out:
        if not rel.endswith(CPP_EXTENSIONS):
            continue
        if not include_3rdparty and rel.startswith("src/3rdparty/"):
            continue
        files.append(rel)
    return sorted(files)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", default=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "qt32", "stock-qt")),
                    help="Qt source root (default: ../qt32/stock-qt)")
    ap.add_argument("--include-3rdparty", action="store_true", help="also scan src/3rdparty")
    ap.add_argument("--tsv", action="store_true", help="print TSV site table only")
    ap.add_argument("--limit", type=int, default=400, help="max sites to print in human mode")
    args = ap.parse_args()
    root = os.path.abspath(args.root)
    if not os.path.isdir(os.path.join(root, "src")):
        print(f"error: {root}/src not found", file=sys.stderr)
        return 2

    files = file_list(root, args.include_3rdparty)
    t_start = time.time()
    timing = bool(os.environ.get("FILC_SCAN_TIMING"))

    def dbg(msg: str) -> None:
        if timing:
            print(f"[timing {time.time() - t_start:6.2f}s] {msg}", file=sys.stderr)

    print(f"scanning {len(files)} tracked C/C++ files under {root}/src"
          + ("" if args.include_3rdparty else " (excluding src/3rdparty)"), file=sys.stderr)

    # Quick filter: parse only files that can contain a pointer-to-int cast
    # or an int-to-pointer cast.  This avoids parsing the whole Qt tree.
    src_pat = re.compile(
        r"(?:\b(?:quintptr|qintptr|uintptr_t|intptr_t|quint64|qint64|uint64_t|int64_t|size_t|ssize_t|qptrdiff)\s*\("
        r"|\b(?:reinterpret_cast|static_cast)\s*<\s*(?:std::)?(?:uintptr_t|intptr_t|quintptr|qintptr|quint64|qint64|uint64_t|int64_t|size_t|ssize_t|qptrdiff)\s*>"
        r"|\(\s*(?:quintptr|qintptr|uintptr_t|intptr_t)\s*\))"
    )
    site_pat = re.compile(
        r"(?:reinterpret_cast|static_cast)\s*<[^;{}()]*\*[^;{}()]*>\s*\("
        r"|\(\s*(?:const\s+)?[A-Za-z_]\w*(?:::\w+)*(?:\s*<[^;{}()]*>)?\s*\*+\s*(?:const\s*)?\)"
    )
    selection_hint = re.compile(r"quintptr|qintptr|uintptr_t|intptr_t")
    source_rels: list[str] = []
    site_rels: list[str] = []
    for rel in files:
        try:
            with open(os.path.join(root, rel), "r", encoding="utf-8", errors="replace") as f:
                raw = f.read()
        except Exception:
            continue
        if src_pat.search(raw):
            source_rels.append(rel)
        if site_pat.search(raw) and selection_hint.search(raw):
            site_rels.append(rel)
    selected = sorted(set(source_rels) | set(site_rels))
    print(f"  {len(source_rels)} files with pointer-to-int casts, "
          f"{len(site_rels)} with pointer casts, {len(selected)} to parse", file=sys.stderr)
    dbg("file filter done")

    # Load and parse selected files once.
    cf_by_rel: dict[str, CppFile] = {}
    pointer_return_funcs: set[str] = set()
    for rel in selected:
        try:
            cf = CppFile(root, rel)
        except Exception as e:
            print(f"warning: cannot read {rel}: {e}", file=sys.stderr)
            continue
        pointer_return_funcs |= {f.short_name for f in cf.functions if f.returns_pointer}
        cf_by_rel[rel] = cf
    dbg(f"parsed {len(cf_by_rel)} files")

    # Seed cross-file field and return taint from source files, then run a small
    # fixed point over the selected files.
    globals_ = GlobalState()
    for rel in source_rels:
        cf = cf_by_rel.get(rel)
        if cf is None:
            continue
        analyze_file(cf, globals_, pointer_return_funcs, collect_globals=globals_, seed_only=True)
    dbg(f"seeded globals: {len(globals_.field_taint)} fields, {len(globals_.return_taint)} return names")

    states: dict[str, FileState] = {}
    for rnd in range(3):
        new_globals = GlobalState()
        new_globals.field_taint = collections.defaultdict(set, globals_.field_taint)
        new_globals.field_origin_lines = collections.defaultdict(set, globals_.field_origin_lines)
        new_globals.return_taint = collections.defaultdict(set, globals_.return_taint)
        new_globals.return_origin_lines = collections.defaultdict(set, globals_.return_origin_lines)
        states = {}
        for rel in site_rels:
            cf = cf_by_rel.get(rel)
            if cf is None:
                continue
            st = analyze_file(cf, globals_, pointer_return_funcs, collect_globals=new_globals)
            states[rel] = st
        changed = False
        for name, origin_lines in new_globals.field_origin_lines.items():
            if origin_lines - globals_.field_origin_lines.get(name, set()):
                changed = True
        for name, origin_lines in new_globals.return_origin_lines.items():
            if origin_lines - globals_.return_origin_lines.get(name, set()):
                changed = True
        globals_ = new_globals
        dbg(f"round {rnd + 1} done, changed={changed}")
        if rnd > 0 and not changed:
            break

    # Build round-trip sites.
    sites: list[RoundTrip] = []
    for rel in site_rels:
        cf = cf_by_rel.get(rel)
        if cf is None:
            continue
        st = states.get(rel)
        if st is None:
            st = analyze_file(cf, globals_, pointer_return_funcs)
        if st.int_to_ptr is None:
            st.int_to_ptr = cf.get_int_to_pointer_casts()
        for (start, end, typ, arg, style) in st.int_to_ptr:
            fn = cf.enclosing_function(start)
            is_tainted, ids, extra = build_ptr_cast_taint(st, globals_, arg, start, end, fn)
            if not is_tainted:
                continue
            # Gather origin(s)
            origins = [st.origins[i] for i in sorted(ids) if i in st.origins]
            if not origins:
                # Direct inline pointer-to-int cast in this expression.
                direct = [sc for sc in st.sources if start <= sc.start and sc.end <= end]
                if direct:
                    sc0 = direct[0]
                    src_line, src_expr, how = sc0.line, sc0.expr, f"inline pointer-to-int {sc0.style}"
                    origin_target = ""
                    origin_kind = "direct"
                else:
                    # Cross-file-only marker: synthesize from matching global
                    # field/return origin lines, or skip if there is no origin.
                    synth = []
                    for w in cf.ident_words(arg):
                        if w in globals_.field_origin_lines:
                            for (ofile, oline, oexpr) in sorted(globals_.field_origin_lines[w]):
                                synth.append((oline, oexpr, f"cross-file pointer-to-int in {ofile}"))
                        if w in globals_.return_origin_lines:
                            for (ofile, oline, oexpr) in sorted(globals_.return_origin_lines[w]):
                                synth.append((oline, oexpr, f"cross-file pointer-to-int in {ofile}"))
                    for cm in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", arg):
                        w = cm.group(1)
                        if w in globals_.return_origin_lines:
                            for (ofile, oline, oexpr) in sorted(globals_.return_origin_lines[w]):
                                synth.append((oline, oexpr, f"cross-file pointer-to-int in {ofile}"))
                    if not synth:
                        continue
                    src_line, src_expr, how = synth[0]
                    origin_target = ""
                    origin_kind = "unknown"
            else:
                o = origins[0]
                for oo in origins:
                    if oo.target_kind == "field":
                        o = oo
                        break
                src_line, src_expr, how = o.line, o.expr, o.how
                origin_target = o.target
                origin_kind = o.target_kind

            line = cf.line_of(start)

            # Classify use and deref evidence.
            status, deref_at, detail = classify_roundtrip_use(cf, start, end, fn, st)

            # Pattern selection.
            if any(st.sources and (start <= sc.start and sc.end <= end) for sc in st.sources):
                pattern = "direct-expr-roundtrip"
            elif origin_kind == "return" or "tainted-return" in how or "cross-file tainted-return" in how:
                pattern = "function-boundary"
            elif origin_kind == "field" or (origin_target and (origin_target in cf.int_fields or origin_target in globals_.field_origin_lines)):
                field_name = origin_target or ""
                cl = cf.enclosing_class(start)
                cls_name = cl.name if cl else ""
                if field_name in cf.atomic_fields or (cls_name == "BindingStatusOrList"):
                    pattern = "atomic-tagged-field"
                elif cls_name == "QModelIndex" and field_name == "i":
                    pattern = "pointer-or-id-field"
                else:
                    pattern = "tagged-integer-field"
            elif re.search(r"(?:quintptr|uintptr_t|intptr_t)\s*\([^)]*[a-zA-Z_]\w*\s*[+\-]", arg) and re.search(r"&|~", arg):
                pattern = "alignment-roundtrip"
            else:
                pattern = "local-roundtrip"
            if "alignment" in arg or re.search(r"~\s*\(\s*[A-Za-z_]\w*\s*-\s*1\s*\)", arg):
                if pattern in ("local-roundtrip", "direct-expr-roundtrip"):
                    pattern = "alignment-roundtrip"

            # Returned pointer: try same-file call deref, then cross-file for
            # distinctive names.
            returned_func = ""
            if status in ("returned-pointer", "returned-local") and fn:
                returned_func = fn.short_name
                # same-file callers
                ev = []
                pat = re.compile(rf"\b{re.escape(returned_func)}\s*\(")
                for m in pat.finditer(cf.clean):
                    if fn.sig_start <= m.start() <= fn.body_start:
                        continue
                    op = m.end() - 1
                    close = match_close(cf.clean, op)
                    if close < 0:
                        continue
                    after = cf.clean[close:close + 80].lstrip()
                    if after.startswith("->") or after.startswith("["):
                        ev.append(f"{cf.rel}:{cf.line_of(close)}")
                    else:
                        p = close
                        while p < len(cf.clean) and cf.clean[p] in " \t\r\n)":
                            p += 1
                        p2 = p
                        while p2 < len(cf.clean) and cf.clean[p2] in " \t\r\n)":
                            p2 += 1
                        # check after closing outer cast/paren
                        if cf.clean[close:close + 120].lstrip().startswith(")") and (
                            cf.clean[p:p + 2] == "->" or cf.clean[p:p + 1] == "["
                        ):
                            ev.append(f"{cf.rel}:{cf.line_of(close)}")
                    before = cf.clean[max(0, m.start() - 4):m.start()].rstrip()
                    if before.endswith("*") and not before.endswith("/*"):
                        ev.append(f"{cf.rel}:{cf.line_of(m.start())}")
                if ev:
                    status = "deref-return-caller"
                    deref_at = ev[0]
                    detail = f"returned from {returned_func}; dereferenced by caller"
                elif len(returned_func) >= 8 and returned_func not in ("operator",):
                    ev = cross_file_deref_evidence(returned_func, cf_by_rel, rel)
                    ev = [e for e in ev if not e.startswith(rel + ":")]
                    if ev:
                        status = "deref-return-caller"
                        deref_at = ev[0]
                        detail = f"returned from {returned_func}; dereferenced by caller"

            # Pointer-or-id note.
            if pattern == "pointer-or-id-field":
                detail = (detail + "; field holds pointer OR integer id").strip("; ")

            sites.append(RoundTrip(
                file=rel,
                line=line,
                pattern=pattern,
                source_line=src_line,
                source_expr=src_expr[:100],
                cast_expr=arg.replace("\n", " ")[:140],
                cast_type=typ,
                status=status,
                deref_at=deref_at,
                detail=detail,
                returned_func=returned_func,
                returned_line=src_line,
            ))

    dbg(f"collected {len(sites)} sites")
    # Sort: files with direct deref first, then file/line.
    sites.sort(key=lambda s: (s.file, s.line, s.pattern))

    dbg("site build done")
    # Merge duplicates (same cast site may be found by multiple cast regexes)
    uniq = []
    seen = set()
    for s in sites:
        key = (s.file, s.line, s.pattern, s.cast_expr)
        if key in seen:
            continue
        seen.add(key)
        uniq.append(s)
    sites = uniq

    if args.tsv:
        print("file\tline\tpattern\tsource_line\tsource\tderef_status\tderef_at\tcast_type\tdetail\tcast_expr")
        for s in sites:
            print(f"{s.file}\t{s.line}\t{s.pattern}\t{s.source_line}\t{s.source_expr}\t{s.status}\t{s.deref_at}\t{s.cast_type}\t{s.detail}\t{s.cast_expr}")
        return 0

    # Human summary
    by_pattern = collections.Counter(s.pattern for s in sites)
    by_status = collections.Counter(s.status for s in sites)
    by_file = collections.Counter(s.file for s in sites)
    print(f"round-trip sites: {len(sites)}")
    print("by pattern:")
    for k, v in by_pattern.most_common():
        print(f"  {v:4d}  {k}")
    print("by dereference status:")
    for k, v in by_status.most_common():
        print(f"  {v:4d}  {k}")
    print("by file (top 25):")
    for k, v in by_file.most_common(25):
        print(f"  {v:4d}  {k}")
    print()
    print("file:line\tpattern\tsource_line\tstatus\tderef_at\tcast_expr")
    for s in sites[:args.limit]:
        extra = f"\t{s.detail}" if s.detail else ""
        print(f"{s.file}:{s.line}\t{s.pattern}\t{s.source_line}\t{s.status}\t{s.deref_at or '-'}\t{s.cast_expr}{extra}")
    if len(sites) > args.limit:
        print(f"... {len(sites) - args.limit} more sites (use --tsv for all)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
