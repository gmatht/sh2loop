# DESIGN: tuple-pattern match arms and receiver-type proof (rust-frontend)

Status: implemented (class 1 and class 2).

## Background

Backend dogfood first-blocker map (13 files):

| class | files |
|---|---|
| match pattern | c, fish, gltf, rust |
| method on receiver (unproven) | java, python, sh, zsh |
| method on array receiver | cuda |
| for-loop iterator chain | vulkan |
| closure parameter pattern | zig |
| call to unknown function | lint |
| assignment target | go |

The two dominant classes are design gaps, not single-line fixes:

1. `match pattern` — match arms whose pattern is a tuple pattern.
2. `method on receiver` — method calls whose receiver type is unproven (`Ty::Unknown`).

## Class 1: tuple-pattern match arms

Evidence (backend sources):

- `sh2perl/src/c_backend.rs:60-64`:
  `match (self, other) { (NumSpec::Num(a, ca), NumSpec::Num(b, cb)) => a == b && ca == cb, (NumSpec::Str, NumSpec::Str) => true, _ => false }`
- `sh2perl/src/c_backend.rs:1610`: `(Some(a), Some(b)) => Some(a.max(b + 1))`
- Similar tuple arms in fish, gltf, rust.

Current rule (main.rs:3323, 9231, 3549): a tuple pattern lowers
through its own plan (`plan_tuple_from_value`); simple elements bind
positionally, and any other element is planned recursively like the
slice plan's elements.

Resolved design (from the `let (a, b) = e;` path, `tuple_destructure_stmt`
at main.rs:2560):

1. A tuple pattern is `syn::Pat::Tuple`: fixed arity, elements are `syn::Pat`.
2. Semantics follow the tuple destructure: the subject must be a proven
   tuple (a tuple value lowers to a native array), hoisted once; each
   element binds by a positional `arrayIndex` read off that copy.
3. An element is a plain name or `_` (a positional bind) or any other
   pattern is planned recursively like the slice plan's elements
   (nested payload patterns, nested tuple patterns, literals).
   Or-patterns refuse: the runtime's test grammar has no `|` operator
   (`tuple pattern (an or-pattern inside an element needs grouping
   the test grammar lacks)`).
4. Each bound name takes the subject's element type: per position
   from a proven tuple's element types; all slots from a proven
   array's element type; otherwise `Ty::Unknown`.

Smallest well-specified first step: a fixed-length tuple pattern against
a tuple subject, where each element may be a plain name or `_`, a nested
payload pattern, a nested tuple pattern, or a literal (like
`let (a, b) = e;`). Or-patterns refuse: the runtime's test grammar has
no `|` operator.

## Class 2: method on receiver (unproven receiver)

Evidence (BACKEND_JS_PLAN.md):

- python: `method map on receiver (no proven JS-equivalent)`
- cuda, vulkan: `push` on an unproven (non-array) receiver
- java, python, sh, zsh: `method X on receiver (no proven JS-equivalent yet)`

Current rule: method dispatch is keyed by (receiver type, method name);
`Ty::Unknown` receivers fall to the refuse arm
(main.rs:12747: `method `{}` on {}receiver (no proven JS-equivalent yet)`).

Resolved design (from the dispatch code):

1. What makes a receiver's type known? The receiver's type is proven when
   `infer_ty(&m.receiver, cx)` returns a concrete `Ty` (Arr, Str, Int,
   Opt, Struct, Enum, Lock, Atomic…, not `Ty::Unknown`). Proven sources:
   a variable's stored type (cx.vars), a method call's proven result
   type (the `(method, receiver kind)` dispatch arms), a tuple's
   per-element types, a fn return, and an annotation
   (`let v: Vec<T> = …` refines an unknown Arr's element type).

2. Which method x receiver-kind pairs have proven JS equivalents?
   From the dispatch arms (the `infer_ty` method-call arms,
   main.rs:4006-4620):
   - Arr receiver: `as_slice`, `iter`/`iter_mut`/`into_iter`/`copied`/
     `cloned` (identity), `first`/`last`/`next` (Option<elem>),
     `get` (Option<elem>), `contains`/`any`/`all` (Bool),
     `find`/`rfind`/`find_map` (Option<elem>).
   - Str receiver: `to_string`, `trim`, `trim_start`, `trim_end`,
     `to_lowercase`, `to_uppercase`, `replace`, `into_owned` (Str);
     `len` (Int); `starts_with`, `ends_with`, `contains`,
     `is_ascii_alphanumeric`, `is_ascii_digit` (Bool); `strip_prefix`/
     `strip_suffix` (Option<Str>); `chars` (Arr(Str)).
   - Opt receiver: `is_none`/`is_some`/`is_some_and` (Bool),
     `unwrap`/`expect` (payload), `then_some`, `map`, `unwrap_or`,
     `copied`/`cloned`.
   - Unknown receiver: a measured convention set still fires (`len` Int,
     `to_string` Str, `contains` Bool, `is_ascii_alphanumeric`/
     `is_ascii_digit` Bool, `strip_prefix`/`strip_suffix` Option<Str>,
     `as_ref`/`as_deref` identity); everything else refuses.
   - Enum receiver: no proven JS-equivalent.
   Statement-position mutators are keyed on (plain variable receiver,
   proven Str or Arr): `push` (Str char append / Arr append),
   `push_str` (Str), `replace_range` (Str).

3. Rule for unknown receivers: refuse loudly (never guess). The only
   exception is the measured convention set above, which the dispatch
   arms answer explicitly.

Smallest well-specified first step: methods on receivers whose type is
provable. Note: array methods (`push`, `len`, `is_empty`) on proven Arr
receivers are already supported (the `push` path at main.rs ~4846 accepts
a plain variable receiver with a proven Arr type); the missing piece is
receiver-type proof for receivers whose type is currently unknown.
