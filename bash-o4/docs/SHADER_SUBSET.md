# Shader subset (slice A — foundations)

Status: **draft / slice A** (2026-12-31). Defines the minimal contract for
extracting a `#@shader` kernel from bash source. This slice defines the
subset and a deterministic extractor; it does **not** emit SPIR-V and does
**not** change the checked-in `fb_spv/*.spv` artifacts.

See also: `PHASE2_GPU.md` ("Declaring exactness in the `.sh` — `#@shader`",
exactness/diagnostic contract) and `TRANSPILATION_BOUNDARY.md` (shaders are a
transpiled target; hand GLSL/SPIR-V is retired only once parity-proven).

## Goal

A bash `#@shader` kernel is the source-of-truth for a shader-shaped
computation. The extractor reads a function annotated with `#@shader` and
emits a normalized, deterministic JSON description (name, params, IO,
uniforms, locals, body ops). Slice B+ lowers that description to GLSL/IR;
this slice only defines and validates the extractable subset.

## Annotation grammar (file-level / function-level)

Pragmas are bash comments (`#@...`), inert to bash. They bind to the next
syntactic block (a function body) as in `PHASE2_GPU.md`.

```text
#@shader exact|approx=f32|approx=f64|approx=i32|approx=fixed:Qm.n [fallback=cpu]
#@shader default exact|approx=...
```

Shader-IO pragmas (slice-A contract, placed immediately before the function,
after the mode pragma; order among them does not matter):

```text
#@shader_stage vertex|fragment|compute
#@in    <name>: <type> [builtin=<gl_name>] [location=<n>]
#@out   <name>: <type> [location=<n>]
#@uniform <name>: <type> [set=<n> binding=<n>]
#@push  <name>: <type> [offset=<n>]          # push-constant field (grouped by host contract)
```

`#@shader default ...` is file-scope only. IO pragmas apply to the next
`#@shader`-annotated function. A function with no `#@shader` mode pragma is
not a shader kernel (the extractor ignores it).

## Supported subset (minimal, real)

The kernel body is a bash function whose statements are restricted to the
forms below. Anything outside this subset is a deterministic extraction error
(`UNSUPPORTED:<kind>`), never silently ignored.

**Purity / effects (required):**
- No pipelines, no redirections, no background/`&`, no subshell side effects.
- Command substitution `$( ... )` is allowed **only** for allowlisted shader
  builtin/constructor calls (the extractor lowers it to a call node; it is not
  executed as a shell command). No other external commands.
- No reads/writes of shell globals except declared `@in`/`@uniform`/`@push`
  and declared locals; no syscalls/alloc/IO.
- Deterministic: no `$RANDOM`, no time, no process state.

**Types (scalar + small vector/matrix):**
- Scalars: `i32`, `u32`, `f32`, `bool`.
- Vectors: `vec2`, `vec3`, `vec4`, `ivec2`, `ivec3`, `ivec4`, `uvec4`.
- Matrices (only when needed): `mat4` (reserved; not required by slice A
  example).
- Samplers (opaque uniforms only): `sampler2D`, `sampler2DArray`.
- No pointers, no strings, no runtime-sized arrays in locals. SSBO/array
  inputs are declared as uniforms/inputs with an explicit interface type and
  are not indexed-arithmetically in slice A beyond fixed builtin access.

**Declarations / statements:**
- `local <type> <name>` and `local <type> <name>=<expr>` (one name per line).
- Assignment: `<name>=<expr>`.
- Vector component write: `<name>.<comp>=<expr>` where `<comp>` is `x|y|z|w|r|g|b|a` (single component, slice A).
- `if <bool-expr>; then <stmts> [elif <bool-expr>; then <stmts>]* [else <stmts>] fi`
- `for ((<name>=<const-i32>; <name> < <const-i32>; <name>+=<const-i32>)); do <stmts>; done`
  (bounded, constant limits/step; required so unrolling/validation is static).
- `return` / final assignment to an `@out` is allowed; no early return from
  inside nested control flow in slice A.

**Expressions (mapped to GLSL):**
- Integer/float/bool literals (`0`, `1.0`, `true`, `false`).
- Variable reference: `<name>`.
- Component access: `<name>.<comp>` / `<name>.<swizzle>` (swizzle limited to
  rgba/xyzw, same-length result type).
- Arithmetic: `+ - * / %` over numeric scalar/vector types (GLSL typing
  rules; slice A extractor records the op, type checking is slice B).
- Comparison: `== != < <= > >=` (yield bool).
- Logical: `&& || !`.
- Builtin constructors/calls (lower-case names mirror GLSL): `vec2 vec3 vec4
  ivec2 ivec3 ivec4 uvec4 float int uint bool`, `textureSize`,
  `texelFetch`, `texture`, `min`, `max`, `clamp`, `mix`, `abs`, `floor`,
  `sqrt`, `dot`, `cross`, `normalize`. The extractor treats these as named
  calls; availability is validated against this allowlist.
- Parenthesized grouping.

**Not supported (slice A):** function calls to other user functions, loops
with non-constant bounds, `while`, `case`, arrays/indexed locals, pointers,
bitwise ops, dynamic texture selection, `break`/`continue`, multiple
assignment, string ops, command execution.

## Inputs / outputs / uniforms mapping

- `@in` maps to a shader input (`location` or builtin such as `gl_FragCoord`,
  `gl_VertexIndex`, `gl_InstanceIndex`). Builtins carry `builtin=...` and no
  location.
- `@out` maps to a shader output (`location` required for fragment colour).
- `@uniform` maps to a descriptor-bound resource (`set`+`binding`) or opaque
  sampler.
- `@push` maps to a push-constant field; field packing/layout is the host
  contract (`PHASE2_GPU.md` descriptor/push-constant block) and is recorded,
  not re-invented here.

The reference host contract for fb0 kernels is:

```text
set 0, binding 0  Blocks SSBO  (readonly CubeRec array)
set 0, binding 1  block atlas  (sampler2DArray, game slot = layer)
set 0, binding 2  OvRecs SSBO   (readonly, overlay pipeline only)
push cam0         vec4  xyz, cos(yaw)
push cam1         vec4  sin(yaw), shift, view_w, view_h
push cfg          ivec4 flags(bit0 crt, bit1 corrupt), spare, spare
```

## Determinism / normalization

The extractor emits JSON with:
- stable key ordering (canonical sort) and stable statement ordering (source
  order);
- normalized whitespace in expressions (single spaces, no trailing space);
- explicit types/defaults for every field;
- no timestamps, no absolute paths, no environment-dependent data.

`bash-o4/tools/shader_extract.py --check <file>` re-extracts and compares the
normalized JSON to a committed/expected reference (or to its own canonical
form) and exits non-zero on drift. This is the slice-A determinism gate.

## Reference example

`bash-o4/shaders/finalize_stub.sh` — a `#@shader`-annotated bash function
corresponding to the `finalize` kernel (`fb_spv/finalize.frag.glsl`): sample
the source texture at the mirrored device pixel and force alpha to 1.0. It
uses the supported subset only (sampler2D uniform, ivec2 locals, texelFetch,
vec4 constructor, component access).

## Out of scope (later slices)

- SPIR-V / GLSL code generation from the extracted form.
- Type checking / exactness verification beyond structural extraction.
- Lowering `rb_frag`/blocks/overlay full kernels (needs SSBO/array/loop
  support beyond this minimal slice).
- Integration with `otr transpile` / `fb_frag.rs` codegen.
