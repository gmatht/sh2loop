//! otranspilerl — the unified transpiler as a library.
//!
//! Statically links the `debashl` core and all nine backend renderers so
//! the whole otranspiler pipeline runs in-process from Rust. Source
//! languages other than shell (`py`/`c`/`pl`/`zsh`/`fish`/`go`) are
//! lowered to the neutral A1 shIR by the per-language frontend
//! executables, spawned as child processes (native). The WASM build
//! replaces that spawn with a clear error — the in-process shell →
//! A1 → any-backend path is fully available there (see `wasi.rs`).
//!
//! The CLI is a library function (`cli`), so a binary is a three-line
//! wrapper (`src/main.rs`).

use std::path::{Path, PathBuf};

pub mod wasi;

// ── the dispatch tables (the single source of truth) ─────────────────
// source extension → frontend executable (relative to the workspace root)
pub const SOURCES: &[(&str, &str)] = &[
    (".py", "sh2perl/frontends/py-sh-go/py-sh-go"),
    (".c", "sh2perl/frontends/c-sh-go/c-sh-go"),
    (".pl", "sh2perl/frontends/perl-sh-go/perl-sh-go"),
    (".zsh", "sh2perl/frontends/zsh-sh-go/zsh-sh-go"),
    (".fish", "sh2perl/frontends/fish-sh-go/fish-sh-go"),
    (".go", "sh2perl/frontends/go-sh/go-sh"),
    (".rs", "sh2perl/frontends/rust-frontend/target/release/rust-frontend"), // release: debug is ~10x+ slower on real backend files
    // .sh and no-ext: the core itself (in-process)
];
// target extension → the in-process backend renderer. `shir` = the
// neutral A1 contract itself (no renderer, passthrough).
pub const TARGETS: &[(&str, &str)] = &[
    (".js", "estree"),
    (".pl", "perl"),
    (".c", "c"),
    (".go", "go"),
    (".py", "python"),
    (".sh", "sh"),
    (".java", "java"),
    (".rs", "rust"),
    (".zig", "zig"),
    (".glsl", "glsl"),
    (".glslv", "glslv"),
    (".shir", "shir"),
    // the shell-family renderers copied from sh2perl/backends/{fish,zsh}
    // into sh2perl/src (the vendored copies predate IrStmt::Function
    // {params}); both consume the A1 contract in-process.
    (".fish", "fish"),
    (".zsh", "zsh"),
];

pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// `path` → source/target language, mirroring the Go wrapper's `langOf`:
/// `-` and `.shir` → "shir", known extensions → the extension, anything
/// else (incl. `.sh` and no extension) → "sh".
pub fn lang_of(path: &str) -> &'static str {
    if path == "-" {
        return "shir";
    }
    let ext = Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("");
    match ext {
        "py" => "py",
        "c" => "c",
        "pl" => "pl",
        "zsh" => "zsh",
        "fish" => "fish",
        "go" => "go",
        "js" => "js",
        "rs" => "rs",
        "zig" => "zig",
        "java" => "java",
        "shir" => "shir",
        _ => "sh",
    }
}

/// Normalise an explicit/source-derived language name to the extension
/// spelling `SOURCES` dispatches on. An unknown source language is refused
/// instead of silently treating it as shell source (which used to miscompile
/// e.g. `--source-lang python` as POSIX shell).
fn normalize_source_lang(lang: &str) -> Result<String, String> {
    let l = lang.strip_prefix('.').unwrap_or(lang);
    let norm = match l {
        "sh" | "bash" | "shell" => "sh",
        "shir" => "shir",
        "py" | "python" => "py",
        "c" => "c",
        "pl" | "perl" => "pl",
        "zsh" => "zsh",
        "fish" => "fish",
        "go" => "go",
        "rs" | "rust" => "rs",
        other => {
            return Err(format!(
                "source language {other:?} not supported (known: sh, shir, py, c, pl, zsh, fish, go, rs)"
            ));
        }
    };
    Ok(norm.to_string())
}

/// Locate the workspace root: `OTRANSPILER_ROOT` env override, else walk
/// up from the current directory until a dir containing `sh2perl` is found.
///
/// The frontends MOVED: they are now their own repository
/// (`otranspiler-frontends`) mounted as `sh2perl/frontends`, so the old
/// "`sh2perl` AND `frontends` as siblings" test stopped matching anywhere and
/// the CLI failed with "cannot locate the workspace root".  Both layouts are
/// accepted: the nested one is authoritative, the sibling one is the legacy
/// layout a not-yet-migrated workspace still has.
pub fn workspace_root() -> Option<PathBuf> {
    if let Ok(r) = std::env::var("OTRANSPILER_ROOT") {
        if !r.is_empty() {
            return Some(PathBuf::from(r));
        }
    }
    let mut dir = std::env::current_dir().ok()?;
    loop {
        let sh = dir.join("sh2perl");
        if sh.is_dir() && (dir.join("frontends").is_dir() || sh.join("frontends").is_dir()) {
            return Some(dir);
        }
        if !dir.pop() {
            break;
        }
    }
    None
}

/// Run a child process, feed it `stdin`, return its stdout on success.
/// Native: `std::process`. WASM: no process spawn in wasm32-wasip1 — the
/// runtime's process interface is not wired yet, so frontends report a
/// clear error instead of failing silently.
#[cfg(not(target_family = "wasm"))]
pub fn run_process(exe: &Path, args: &[&str], stdin: &[u8]) -> Result<Vec<u8>, String> {
    use std::io::Write;
    let mut child = std::process::Command::new(exe)
        .args(args)
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .map_err(|e| format!("spawn {}: {}", exe.display(), e))?;
    if let Some(mut child_stdin) = child.stdin.take() {
        let _ = child_stdin.write_all(stdin);
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("run {}: {}", exe.display(), e))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(format!("{} failed: {}", exe.display(), err.trim()));
    }
    Ok(out.stdout)
}

#[cfg(target_family = "wasm")]
pub fn run_process(exe: &Path, _args: &[&str], _stdin: &[u8]) -> Result<Vec<u8>, String> {
    Err(format!(
        "process spawn not available in this build (needed to run {}); \
         run the source->shir frontend externally and feed the A1 JSON via '-' or a .shir file",
        exe.display()
    ))
}

/// Read a whole file. Tries a real file read first; falls back to treating
/// the argument as literal source text (mirrors the core's `--shir`
/// dispatch).
fn read_source(src: &str) -> Result<String, String> {
    // byte-preserving: invalid-UTF-8 bytes decode to PUA markers (the
    // estree corpus has non-UTF-8 examples — fs::read_to_string would fail
    // on them and the gate reported "stream did not contain valid UTF-8").
    // byte-preserving with the ESTREE marker base (U+F800+byte): the
    // emitter's map_raw_bytes (src/estree.rs) detects 0xF800..=0xF8FF and
    // turns them back into raw bytes. bytes_to_marked_lossy uses 0xE000
    // — the emitter misses those and the output differs (verified on
    // utf8-non-utf8-content.sh). Valid UTF-8 passes through as-is.
    let decode = |bytes: &[u8]| -> String {
        match String::from_utf8(bytes.to_vec()) {
            Ok(s) => s,
            Err(_) => bytes
                .iter()
                .map(|&b| {
                    if b < 0x80 {
                        b as char
                    } else {
                        char::from_u32(0xF800 + b as u32).unwrap_or('\u{FFFD}')
                    }
                })
                .collect(),
        }
    };
    match std::fs::read(src) {
        Ok(bytes) => Ok(decode(&bytes)),
        Err(_) if !src.contains(' ') => {
            match std::fs::read(src) {
                Ok(bytes) => Ok(decode(&bytes)),
                Err(e) => Err(format!("read {src}: {e}")),
            }
        }
        Err(_) => Ok(src.to_string()),
    }
}

/// In-process shell source → neutral A1 shIR JSON (the same path the core's
/// `--shir <file> --raw` takes: `ast_to_ir`, A2 `var_types` included). A
/// parse failure emits the canonical empty Program — never empty stdout.
pub fn shell_to_shir(content: &str) -> String {
    let mut t = PhaseTimer::new("parse");
    let (commands, lines) = match debashl::Parser::new(content).parse_with_lines() {
        Ok(p) => p,
        Err(_) => {
            return debashl::shir_json::shir_to_shir_json(&debashl::shir::ast_to_ir(&[]));
        }
    };
    t.lap("ast_to_ir(transforms)");
    let prog = debashl::shir::ast_to_ir_with_lines(&commands, &lines);
    t.lap("shir_json");
    debashl::shir_json::shir_to_shir_json(&prog)
}

/// Byte-equality oracle mode — the deleted CLI layer's `--shir FILE
/// --raw` contract ("the long-standing --shir --raw lie"): the payload
/// is the FULL pipeline (`ast_to_ir` — no stmt_lines — plus
/// `shir_to_shir_json` with the A2 annotations attached); the "raw"
/// meant only the SUPPRESSED TRAILING NEWLINE, which the caller (the
/// CLI's --raw arm) handles. A parse failure emits the canonical empty
/// Program — never empty stdout (frontends byte-match the core on this
/// shape for unparseable inputs).
pub fn shell_to_shir_contract(content: &str) -> String {
    let commands = match debashl::Parser::new(content).parse() {
        Ok(c) => c,
        Err(_) => {
            return debashl::shir_json::shir_to_shir_json(&debashl::shir::ast_to_ir(&[]));
        }
    };
    let prog = debashl::shir::ast_to_ir(&commands);
    debashl::shir_json::shir_to_shir_json(&prog)
}

/// The canonical parse-error ESTree fallback: a Program whose only
/// statement is `process.exit(2)` — the estree runner executes it and exits
/// 2, matching bash's syntax-error verdict. The plain empty Program would
/// exit 0 ("exit code (bash=2 estree=0)" gate failures on
/// parse-double-semicolon.sh etc.).
pub fn parse_error_estree_fallback() -> String {
    // static (otranspilerl has no direct serde_json dep — this mirrors the
    // old CLI's fallback byte-for-byte)
    r#"{"type":"Program","sourceType":"module","body":[{"type":"ExpressionStatement","expression":{"type":"CallExpression","callee":{"type":"MemberExpression","object":{"type":"Identifier","name":"process"},"property":{"type":"Identifier","name":"exit"},"computed":false,"optional":false},"arguments":[{"type":"Literal","value":2,"raw":"2"}],"optional":false}}]}"#.to_string()
}

/// The parse-error Perl fallback: a program that exits 2, matching bash's
/// syntax-error verdict (the plain empty program exits 0 — the gate's
/// "exit code (bash=2 perl=0)" failures on parse-double-semicolon.sh,
/// parse-unexpected-end-of-input.sh, …). The diagnostic goes to stderr
/// the way bash prints it, so stdout stays empty for both sides.
pub fn parse_error_perl_fallback(msg: &str) -> String {
    // The message goes into a double-quoted Perl string: escape the
    // backslash FIRST, then every character Perl would interpolate
    // (quotes, `$`, `@`, backticks) — a raw `` ` `` in the parser's
    // "unterminated `${`" message otherwise swallows the rest of the file.
    let msg = msg
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('$', "\\$")
        .replace('@', "\\@")
        .replace('`', "\\`")
        .replace('\n', "\\n");

    format!(
        "#!/usr/bin/env perl\n\
         use strict;\n\
         use warnings;\n\
         print STDERR \"syntax error: {msg}\\n\";\n\
         exit 2;\n"
    )
}

/// The parse-error PYTHON fallback: a program that prints the diagnostic to
/// stderr and exits 2 — bash's syntax-error verdict. The `py` target had no
/// fallback at all, so an unparseable source rendered the EMPTY program,
/// which exits 0 (`parse-double-semicolon`, `parse-error-doublesemicolon`,
/// `parse-parameter-expansion-eof`, `parse-paren-after-do` and
/// `parse-unexpected-end-of-input` all showed bash rc 2 vs python rc 0).
/// Parity with the Perl/Rust fallbacks above: stdout stays empty on both
/// sides, only the verdict moves.
pub fn parse_error_python_fallback(msg: &str) -> String {
    // The message is a Python string literal: escape the backslash FIRST,
    // then the quote, the newline and the two characters Python itself
    // would interpret inside a normal literal.
    let msg = msg
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('\n', "\\n")
        .replace('\r', "\\r")
        .replace('\t', "\\t");
    format!(
        "#!/usr/bin/env python3\n\
         import sys\n\
         sys.stderr.write(\"syntax error: {msg}\\n\")\n\
         sys.exit(2)\n"
    )
}

/// The parse-error RUST fallback: a program that prints the diagnostic to
/// stderr and exits 2 — bash's syntax-error verdict. The `rs` target had no
/// fallback at all, so an unparseable script rendered the EMPTY program,
/// which exits 0 (`fail-rs` "bash_rc=2 rust_rc=0" on parse-double-semicolon,
/// parse-error-doublesemicolon, parse-parameter-expansion-eof,
/// parse-paren-after-do and parse-unexpected-end-of-input). estree and perl
/// already had this parity; the message goes through `eprintln!("{}", …)`
/// with a separate argument so braces/quotes in the parser's text cannot
/// collide with a format string.
pub fn parse_error_rust_fallback(msg: &str) -> String {
    // The message is a RAW-STRING ARGUMENT and never the format string: the
    // parser's own text can contain `${`, `{` and `"`, which a format literal
    // would read as a placeholder or a premature end of string. `"#` is the
    // only sequence that closes `r#"…"#`, so it is neutralised.
    let msg = msg.replace("\"#", "'#");
    format!(
        "fn main() -> std::process::ExitCode {{\n    eprintln!(\"{{}}\", r#\"syntax error: {msg}\"#);\n    std::process::ExitCode::from(2)\n}}\n"
    )
}

/// A1 shIR JSON → target source, entirely in-process. `lang` is the bare
/// target name (`c`, `js`, `pl`, `sh`, `go`, `rs`, `zig`, `java`, `py`,
/// `shir`, or the backend kind `estree`/`perl`/`python`/`rust`); a leading
/// dot is tolerated. `shir` returns the A1 unchanged. Dispatches through
/// the `TARGETS` table (ext → backend kind) exactly like the Go wrapper.
/// Embed-profile options (the purify design, PLAN §10): render a shell
/// snippet as an embeddable Perl FRAGMENT — statements only, no preamble,
/// host-scope reuse, analysis-driven refusals. The host text outside the
/// construct's span is never touched by this API (the harvester/splice
/// engine owns it); the fragment + `required_host_bindings` + `refusals`
/// are the entire contract (docs/embed-contract.md).
#[derive(Default, Clone, Debug)]
pub struct EmbedOpts {
    /// Names the host program declares in the enclosing scope (the
    /// harvester's membership list).
    pub host_scope: Vec<String>,
    /// Backtick semantics: preserve trailing newlines (Perl `qx` doesn't
    /// strip; bash `$()` does).
    pub backtick: bool,
    /// Emit English.pm names instead of normalizing to `$/`/`$!`/`$@`.
    pub english: bool,
}

/// A1 → embeddable Perl fragment (same ingress as `render`: A1 in, the
/// shared restructure/strip passes, then the embed renderer). Returns the
/// full `EmbedResult` — the CLI prints the fragment on stdout and the
/// bindings/refusals on stderr, so stdout stays splice-clean.
pub fn render_embed(a1: &str, opts: &EmbedOpts) -> Result<debashl::ir::EmbedResult, String> {
    let mut prog = debashl::shir_json_in::shir_json_to_ir(a1)?;
    debashl::shir_passes::restructure_goto_only(&mut prog);
    debashl::shir_passes::strip_cfor(&mut prog);
    Ok(debashl::ir::shir_to_perl_embed(
        &prog,
        &debashl::ir::EmbedCtx {
            host_scope: opts.host_scope.clone(),
            backtick_newlines: opts.backtick,
            english_names: opts.english,
        },
    ))
}

/// Render a shell snippet to an embeddable Perl fragment, given a snippet
/// A1 JSON string (`render_embed` does the full pipeline from A1).
/// The sh→js compile pipeline: shell source → the estree AFTER the
/// moved estreeToJs head passes (the wasm's prefix — the JS side
/// continues at pass #5). Returns `{"estree": <estree JSON>}` — the
/// same shape the current `transpile` returns, but with the head passes
/// already applied in-process (no JS-side re-run).
pub fn compile(src: &str, _opts: &str) -> Result<String, String> {
    // a parse failure degrades to the empty program — the same behavior
    // the transpile path has (shell_to_shir's Err arm), so a broken
    // script compiles to the empty JS instead of erroring.
    let (commands, lines) = match debashl::Parser::new(src).parse_with_lines() {
        Ok(p) => p,
        Err(_) => (Vec::new(), Vec::new()),
    };
    let mut prog = debashl::shir::ast_to_ir_with_lines(&commands, &lines);
    // loop-opt (LICM-lite, estree-20260813-182436/201235): hoist the
    // leading loop-invariant run of statements out of every While/For/
    // DoWhile body so the emitted code stops re-deriving the same
    // products/arith per iteration (the game's per-cell index math, the
    // texture generators' invariant glyph geometry). Program-level, so it
    // plugs here (the WASM compile channel the browser game uses), NOT in
    // ast_to_ir — the --shir export and the perl/c channels stay
    // byte-identical.
    debashl::shir_passes::loop_opt::hoist_loop_invariants(&mut prog);
    // The browser/ESTree channel is a JS target too: a `/dev/fb0` write the
    // lift did not lower has no primitive there, and this entry is reached
    // from the wasm build as well as the CLI.
    if let Some(e) =
        debashl::transforms::unlifted_write_refusal(&prog.stmts, &prog.stmt_lines, "js", None)
    {
        return Err(e);
    }
    let estree = debashl::shir::shir_to_estree_compiled(&prog);
    // the estree JSON embeds directly into the envelope (estree_to_json
    // is a complete JSON object)
    Ok(format!("{{\"estree\":{}}}", debashl::estree::estree_to_json(&estree)))
}

/// A1 ingress shared by `render` and `shir_opt` — the EXACT pass sequence
/// the backend receives, so the GUI can show the optimized contract
/// without drift. Returns the lowered program + canonical target kind.
/// The canonical target kind for a `lang` spelling (bare name or
/// extension) — the TARGETS lookup `ingest` and the one-shot
/// `render_exported_prog` share, so both spell exactly the same error.
fn canonical_kind(lang: &str) -> Result<String, String> {
    let lang = lang.strip_prefix('.').unwrap_or(lang);
    TARGETS
        .iter()
        .find(|(ext, _)| *ext == format!(".{lang}").as_str())
        .or_else(|| TARGETS.iter().find(|(_, k)| *k == lang))
        .map(|(_, k)| k.to_string())
        .ok_or_else(|| {
            format!("target {lang:?} not wired (known: js, pl, c, go, py, sh, java, rs, zig, glsl, glslv, fish, zsh, shir)")
        })
}

/// Env-gated phase timer (`SH2_TIMING=1`). Diagnostic only — it changes no
/// output, so it is deliberately not part of any cache key.
pub(crate) struct PhaseTimer(Option<(&'static str, std::time::Instant)>);

impl PhaseTimer {
    pub(crate) fn new(name: &'static str) -> Self {
        if std::env::var_os("SH2_TIMING").is_some() {
            PhaseTimer(Some((name, std::time::Instant::now())))
        } else {
            PhaseTimer(None)
        }
    }
    pub(crate) fn lap(&mut self, name: &'static str) {
        if let Some((prev, t)) = self.0.as_mut() {
            eprintln!("sh2: timing: {prev} {:.3}s", t.elapsed().as_secs_f64());
            *prev = name;
            *t = std::time::Instant::now();
        }
    }
}

impl Drop for PhaseTimer {
    fn drop(&mut self) {
        if let Some((name, t)) = self.0 {
            eprintln!("sh2: timing: {name} {:.3}s", t.elapsed().as_secs_f64());
        }
    }
}

fn ingest(a1: &str, lang: &str) -> Result<(debashl::ir::IrProgram, String), String> {
    let kind = canonical_kind(lang)?;
    let mut prog = debashl::shir_json_in::shir_json_to_ir(a1)?;
    ingress_normalize(&mut prog, &kind);
    Ok((prog, kind))
}

/// The FRONTEND TYPED INGRESS (py-sh-go first; the other imperative
/// frontends share the same A1 dialect). A frontend spells a numeric
/// literal as a `Str` and records the domain only in the A2 verdict, and
/// its `if` TEST references arrive inside shell words, so the shell
/// analyses never see what the source language meant:
///
/// * capture-fold — a command substitution whose body is a constant
///   `echo` folds to the literal it prints (`v = $(echo hi)`), the fold
///   the bash pipeline gets in `ast_to_ir`;
/// * int-lift — an `Int`-typed single-def name whose value is a numeric
///   literal (or literal arithmetic) becomes the shIR `Int`, so the
///   renderers' numeric homes apply;
/// * scoped-hoist — a main-scope name assigned once at the top level and
///   read only from a conditional's TEST becomes a Declaration, which owns
///   its binding at any depth (the analysis that feeds every renderer's
///   local-vs-global verdict records a test read as `top: false`, so the
///   name otherwise falls all the way back to global/environment storage);
/// * copy-propagation (typed) — the const fold of the transform phase plus
///   an `Int`-typed numeric-literal def, so `x = 1 + 2; print(x)` renders
///   `print(3)` instead of a discarded store and a read of an unbound name;
/// * dead-store-elim — only for the store that fold made dead.
///
/// Every step is refuse>guess and a no-op on a program that already
/// carries the shell convention. `ingress_normalize` and `shir_opt` both
/// run it, so the exported A1 is exactly what the renderers receive.
pub fn frontend_ingress(prog: &mut debashl::ir::IrProgram) {
    // A bash `${!prefix*}` / `${!prefix@}` name listing reads every
    // matching variable, so copy-prop/DSE below must not drop those stores.
    if debashl::shir_passes::optimize::has_var_prefix_listing(prog) {
        return;
    }
    // redundant-store-elim BEFORE the dead-store census: a frontend emits
    // an unconditional store the next unconditional store overwrites
    // (`x = "a"; x = "b"`, py-sh-go t07), which makes the name
    // MULTI-ASSIGNED — so the const analysis calls it `Var` and
    // dead-store-elim must keep both stores however dead the first is.
    // Dropping the overwritten store in the IR first leaves ONE live
    // definition, which is what every renderer's own single-def analysis
    // needs to bind it as a plain local. Refuse>guess lives in the pass:
    // any read, observer or indirect access between the two stores keeps
    // both.
    let _ = debashl::transforms::redundant_store_elim::transform(&mut prog.stmts);
    {
        use debashl::shir_passes::Transform;
        let ctx = debashl::shir_passes::PassContext::default();
        debashl::shir_passes::frontend_capture_fold::FrontendCaptureFold.run(prog, &ctx);
        debashl::shir_passes::frontend_int_lift::FrontendIntLift.run(prog, &ctx);
        debashl::shir_passes::scoped_hoist::ScopedHoist.run(prog, &ctx);
        let ints = debashl::shir_passes::frontend_types::int_names(prog);
        // (const-folding only — NOT the dead-store/echo-return family: a
        // frontend's `echo` stays its own command, which the renderers lower
        // natively; the transform phase's echo-return fold rewrites it into
        // the shell `Output` node and the frontend print changes shape.)
        let _ = debashl::transforms::copy_propagation::transform_with_types(&mut prog.stmts, &ints);
        // a store whose value was folded away as DEAD (a frontend's
        // unconditional-then-overwritten pair — `x = "a"; x = "b"`, t07)
        // is only visible as `let _ = …` to the renderer; the shared DSE
        // removes it in the IR, where every backend agrees.
        let _ = debashl::transforms::dead_store_elim::transform(&mut prog.stmts);
    }
}

/// The FRONTEND A1 ingress pass set — everything `ingest` runs on a
/// program after the JSON ingress, factored out so the one-shot
/// `render_exported_prog` (shell source → `ast_to_ir` → HERE → backend)
/// applies the identical normalisations to a program that never went
/// through the JSON round-trip.
fn ingress_normalize(mut prog: &mut debashl::ir::IrProgram, kind: &str) {
    // The A1 `stmt_lines` markup is indexed against the list that arrived.
    // The passes below can drop (a dead self-assignment) or rewrite a
    // statement, so an index into one list does NOT name the same
    // statement in the other — for `x="$x"` + `tee /dev/fb0` the dead
    // assignment went away and the device write became index 0 while the
    // markup still said 1, which read as "line unknown" for a statement
    // the parser had a line for. Snapshot the incoming list and re-align
    // the surviving statements to their origin by identity (greedy,
    // order-preserving: a dropped statement takes its entry with it, a
    // rewritten one has no origin and gets none — a missing line is
    // recoverable, a wrong one is not).
    let before: Vec<debashl::ir::IrStmt> = prog.stmts.clone();
    let old_lines = prog.stmt_lines.clone();
    // FRONTEND A1 ingress — the deleted CLI layer's --shir-in-* contract:
    // process_subst + OPT-IN text-ops, NEVER the full transform set (the
    // full set fires echo-return on frontend-emitted Function nodes and
    // breaks the estree runtime's call vocabulary — py-sh-go t52_full_prog
    // emitted empty stdout; the old CLI's lib.rs documented the same
    // "changed constructs that were already passing" rationale). The bash
    // source path applies the worker transforms INSIDE ast_to_ir; a
    // frontend contract is already-lowered IR, not shell to re-lower.
    debashl::transforms::process_subst::transform_program(&mut prog);
    // split-set: `set[int]` → small ∪ big partitions (runtime routing).
    // A frontend-lowering optimization, safe on already-lowered IR (a
    // pure rewrite of the setArray/setArrayAppend/sorted*Join pattern).
    // Self-gated by SH2_SPLIT_SETS (set at -O3/-O4 by the CLI), so it
    // fires only on the speed profile.
    debashl::transforms::split_set::transform(&mut prog.stmts);
    if std::env::var("SH2_TRANSFORMS")
        .map(|v| v.split(',').any(|s| s.trim() == "text-ops"))
        .unwrap_or(false)
    {
        debashl::transforms::text_ops::normalize_frontend_constructs(&mut prog.stmts);
    }
    // Frontend-shape normalisations (shared, backend-neutral, refuse>guess):
    //   counted-arith-forinit — recover `ForInit` from the structured-Arith
    //     counted whiles the frontends emit (native counted loop in every
    //     renderer, and the prerequisite of the fusion below);
    //   append-to-store — a counted loop's `a = append(a, v)` → `a[i] = v`
    //     (native store, and the shape the CUDA map candidacy / fusion
    //     key on);
    //   fuse-fill-consume — a covering fill + same-space consumer become
    //     ONE loop with the fill RHS forwarded (no materialisation). This
    //     is the squares-map shape end to end.
    // All three are semantics-preserving on already-lowered IR; they only
    // fire on their exact shapes (see each module's veto list).
    debashl::transforms::counted_arith_forinit::transform(&mut prog.stmts);
    debashl::transforms::append_to_store::transform(&mut prog.stmts);
    debashl::transforms::fuse_fill_consume::transform(&mut prog.stmts);
    //   else-if-flatten — an `else` whose ONLY statement is an `If` IS an
    //     `elif`. Frontends differ here (the sh frontend fills `elsifs`;
    //     the py/c lowering nests the whole chain inside `else`), and every
    //     renderer emits the chain shape from `elsifs`, so normalise it
    //     once. Purely structural and semantics-free.
    debashl::transforms::else_if_flatten::transform(&mut prog.stmts);
    // const-capture-fold: a command substitution whose body is exactly one
    // constant `echo` folds to the string literal (`x = $(echo hi)` →
    // `x = "hi"`), so the backend emits the value instead of building an
    // output-buffer capture block. Both spellings fire: the lowered
    // `Output` form and the frontend's `exec(echo, [literals])` form
    // (py-sh-go's `subprocess.run([…], capture_output=True).stdout.strip()`,
    // t33/t34). Refuse-on-doubt: any variable word, flag, redirect or
    // extra statement vetoes.
    debashl::transforms::const_capture_fold::transform(&mut prog.stmts);
    // method-lowerings: backend-neutral method calls a frontend emits as
    // MethodCall nodes — `abs` on an int receiver and `reverse` on an
    // array receiver. Shared by every frontend's A1 ingress (the shell
    // pipeline never emits these nodes, so it is a no-op there).
    debashl::transforms::method_lowerings::transform(&mut prog.stmts);
    // A1 ingress: restructure Label/Goto into structured flow (the shared
    // pass — the CLI's --shir-in-estree/--shir-in-perl run the same
    // restructure_goto_only; without it frontend A1 carrying C `goto`
    // reaches the renderers' Label/Goto arms instead of DoWhile/While).
    // The ESTREE target has no Label/Goto arm — a surviving jump renders as
    // `sh2.unsupported("goto <label>")` and dies at runtime — so it runs
    // restructure_goto_if_present: jump-free programs stay byte-identical
    // (the predicate gates the pass), while a goto-bearing program is
    // restructured instead of refused. strip_cfor and the echo/const folds
    // stay off for estree: that emitter handles cfor and the exec-call echo
    // form natively, and its direct-path output must stay unchanged.
    if kind == "estree" {
        debashl::shir_passes::restructure_goto_if_present(&mut prog);
    } else {
        frontend_ingress(&mut prog);
        debashl::shir_passes::restructure_goto_only(&mut prog);
        // rich nodes (C-style ForInit) → the shell-flavored A1 the renderers
        // expect; a survivor means this pipeline forgot the strip.
        debashl::shir_passes::strip_cfor(&mut prog);
        // Constant-echo lowering: `echo <literals>` → native
        // `IrStmt::Output`, so every backend emits its host language's
        // print instead of a runtime word-printing helper
        // (`__sh_print_words` / `sh2.printWords`). Skips the ESTREE
        // target for the same reason as the passes above: its emitter
        // handles the exec-call form natively and its direct-path
        // output must stay unchanged.
        {
            use debashl::shir_passes::Transform;
            let ctx = debashl::shir_passes::PassContext::default();
            // -Os size fold: `1 + 2` -> `3` (a no-op at the -Og default).
            // Run before EchoFold so a folded constant can also fold the
            // echo (`print(1+2)` -> `print!("3")`).
            debashl::shir_passes::transform::ConstantFold.run(&mut prog, &ctx);
            if debashl::shir::size_opt_enabled() {
                // Propagate single-site const values so `print(x)` with
                // `x = 1 + 2` folds too. `const_prop` consults
                // `prog.var_const`, so attach the verdicts first.
                prog.var_const = debashl::shir::analyze_var_const(&prog)
                    .into_iter()
                    .filter(|(_, k)| matches!(k, debashl::ir::VarKind::Const))
                    .collect();
                debashl::shir_passes::optimize::const_prop(&mut prog);
            }
            debashl::shir_passes::echo_fold::EchoFold.run(&mut prog, &ctx);
        }
    }
    let mut lines = Vec::new();
    let mut cursor = 0usize;
    let same_len = prog.stmts.len() == before.len();
    for (i, st) in prog.stmts.iter().enumerate() {
        // A same-length rewrite (`echo …` → `Output`) happens IN PLACE, so
        // position still names the same statement; only when a pass drops
        // or inserts a statement does the list need identity matching.
        let j = if same_len {
            Some(i)
        } else if let Some(pos) = before[cursor..].iter().position(|b| b == st) {
            let j = cursor + pos;
            cursor = j + 1;
            Some(j)
        } else {
            None
        };
        let Some(j) = j else { continue };
        if let Some((_, line)) = old_lines.iter().find(|(k, _)| *k == j) {
            lines.push((i, *line));
        }
    }
    prog.stmt_lines = lines;
}

/// The OPTIMIZED A1 contract — exactly what `render(a1, lang)` feeds its
/// backend, serialized back to shIR JSON. The GUI shows this next to the
/// raw frontend output so the ingress passes are inspectable.
pub fn shir_opt(a1: &str, lang: &str) -> Result<String, String> {
    let (mut prog, kind) = ingest(a1, lang)?;
    // the frontend-typed ingress runs BEFORE any backend consumes the
    // program, so the exported A1 is exactly what the renderers receive.
    if kind != "estree" {
        frontend_ingress(&mut prog);
    }
    Ok(debashl::shir_json::shir_to_shir_json(&prog))
}

/// Static-analysis facts for annotation consumers (py2cy.js): per-scope
/// variable facts from the Rust core analyses, as JSON. Input: A1 JSON
/// from any frontend. `python` selects the language reading — Python
/// (`IntervalConfig::python`: floor `%`/`//`, unbounded ints with the
/// wrap-poison quarantine) vs bash (wrapping i64, truncating `%`, no
/// quarantine since wrapping is exact there).
///
/// Schema: `{"mode": "python"|"bash", "scopes": [{"name": "<top>"|fn,
/// "assigned": [...], "params": [...], "globals": [...], "nonlocals": [...],
/// "vars": {name: {"type": "int"|"float"|"str"|"any"|...,
/// "range": ["lo","hi"]|null, "width": "i32"|"i64"|null,
/// "bigint": bool, "vetoed": bool,
/// "declare": {"kind": "int", "width": "i32"|null} | {"kind": "float", "width": null} | null}}}]}`.
/// `declare` is the final per-var decision from `shir::analyze_declares`
/// (null = refuse); `globals`/`nonlocals` are the scope's `global`/
/// `nonlocal` names from the frontend (absent = none). Consumers render
/// `declare` verbatim and never reimplement the policy.
/// Ranges are decimal strings (i128 can exceed JSON numbers). `vetoed`
/// is the raw per-scope use-safety+quarantine verdict; consumers union
/// vetoes across scopes for module-level names (a function may
/// `global`-write them — invisible in A1).
pub fn analyze(a1: &str, python: bool) -> Result<String, String> {
    use debashl::shir::{analyze_big_i53, analyze_bigint_homed, analyze_scopes};
    let (prog, _) = ingest(a1, "shir")?;
    // per-scope ranges come from analyze_scopes (fresh walk per scope,
    // so parameters stay unknown; bash-walk claims are supersets of the
    // Python truth — sound for typing, occasionally wider than needed).
    // `python` selects the reading: floor `%`/`//` tolerance plus the
    // wrap-poison quarantine; bash wrapping is exact (no quarantine).
    let homed = analyze_bigint_homed(&prog);
    let i53 = analyze_big_i53(&prog);
    let scopes = analyze_scopes(&prog, python);
    let vt: std::collections::HashMap<String, String> = prog
        .var_types
        .iter()
        .map(|(n, t)| {
            let s = match t {
                debashl::ir::IrType::Int => "int",
                debashl::ir::IrType::Str => "str",
                debashl::ir::IrType::Any => "any",
                debashl::ir::IrType::Float(_) => "float",
                debashl::ir::IrType::Int32 => "int32",
                debashl::ir::IrType::Int64 => "int64",
                debashl::ir::IrType::Int128 => "int128",
                debashl::ir::IrType::UInt32 => "uint32",
                debashl::ir::IrType::UInt64 => "uint64",
                debashl::ir::IrType::UInt128 => "uint128",
                // AsciiStr is a core IrType variant (sh2perl/src/ir.rs:64)
                // carrying the ASCII-only annotation, not a distinct scalar
                // type: it lowers exactly like Str. Without this arm the whole
                // CLI fails to compile (E0004), which starves every backend
                // gate. Keep this list in step with IrType.
                debashl::ir::IrType::AsciiStr => "str",
            };
            (n.clone(), s.to_string())
        })
        .collect();
    // function params never declare (a parameter may be any object at
    // the call site). A1 carries them on Function nodes, but ingress
    // drops the field — read them from the raw JSON here (authoritative;
    // subs carry theirs in-IR).
    fn fn_params_json(v: &serde_json::Value, out: &mut std::collections::HashMap<String, Vec<String>>) {
        let arr = v.get("stmts").and_then(|s| s.as_array()).cloned().unwrap_or_default();
        let subs = v.get("subs").and_then(|s| s.as_array()).cloned().unwrap_or_default();
        fn walk(
            stmts: &[serde_json::Value],
            out: &mut std::collections::HashMap<String, Vec<String>>,
        ) {
            for s in stmts {
                if s.get("type").and_then(|t| t.as_str()) == Some("Function") {
                    if let Some(name) = s.get("name").and_then(|n| n.as_str()) {
                        let params = s
                            .get("params")
                            .and_then(|p| p.as_array())
                            .map(|a| {
                                a.iter().filter_map(|e| e.as_str().map(|x| x.to_string())).collect()
                            })
                            .unwrap_or_default();
                        out.entry(name.to_string()).or_insert(params);
                    }
                }
                if let Some(body) = s.get("body").and_then(|b| b.as_array()) {
                    walk(body, out);
                }
            }
        }
        walk(&arr, out);
        for s in &subs {
            if let Some(body) = s.get("body").and_then(|b| b.as_array()) {
                walk(body, out);
            }
        }
    }
    let mut json_params: std::collections::HashMap<String, Vec<String>> =
        std::collections::HashMap::new();
    if let Ok(v) = serde_json::from_str::<serde_json::Value>(a1) {
        fn_params_json(&v, &mut json_params);
    }
    // Per-function `global`/`nonlocal` names, read from the raw A1 like
    // params (same walk shape, same first-wins shadowing semantics): the
    // frontend emits them as `Global`/`Nonlocal` statement nodes (absent =
    // none), and a C local would shadow the outer binding, so declared
    // names in these sets never declare. Module-level occurrences are
    // no-ops (already global) and are not recorded.
    fn fn_scopedecls_json(
        v: &serde_json::Value,
        out: &mut std::collections::HashMap<String, (Vec<String>, Vec<String>)>,
    ) {
        fn str_list(o: &serde_json::Value) -> Vec<String> {
            o.get("names")
                .and_then(|a| a.as_array())
                .map(|a| {
                    a.iter()
                        .filter_map(|e| e.as_str().map(|x| x.to_string()))
                        .collect()
                })
                .unwrap_or_default()
        }
        // Collect Global/Nonlocal names in this subtree, stopping at
        // nested Function nodes (their own scope collects theirs).
        fn collect_direct(s: &serde_json::Value, g: &mut Vec<String>, n: &mut Vec<String>) {
            match s {
                serde_json::Value::Array(a) => {
                    for e in a {
                        collect_direct(e, g, n);
                    }
                }
                serde_json::Value::Object(m) => {
                    match m.get("type").and_then(|t| t.as_str()) {
                        Some("Function") => {}
                        Some("Global") => g.extend(str_list(s)),
                        Some("Nonlocal") => n.extend(str_list(s)),
                        _ => {
                            for v in m.values() {
                                collect_direct(v, g, n);
                            }
                        }
                    }
                }
                _ => {}
            }
        }
        // Single recursive walk: every Function node sets its own
        // scope (first wins on shadowing); all other values recurse.
        fn walk_body(
            v: &serde_json::Value,
            out: &mut std::collections::HashMap<String, (Vec<String>, Vec<String>)>,
        ) {
            match v {
                serde_json::Value::Array(a) => {
                    for e in a {
                        if e.get("type").and_then(|t| t.as_str()) == Some("Function") {
                            if let Some(name) = e.get("name").and_then(|nn| nn.as_str()) {
                                let mut g = Vec::new();
                                let mut n = Vec::new();
                                if let Some(body) = e.get("body") {
                                    collect_direct(body, &mut g, &mut n);
                                }
                                out.entry(name.to_string()).or_insert((g, n));
                            }
                        }
                        walk_body(e, out);
                    }
                }
                serde_json::Value::Object(m) => {
                    for vv in m.values() {
                        walk_body(vv, out);
                    }
                }
                _ => {}
            }
        }
        let arr = v.get("stmts").and_then(|s| s.as_array()).cloned().unwrap_or_default();
        let subs = v.get("subs").and_then(|s| s.as_array()).cloned().unwrap_or_default();
        walk_body(&serde_json::Value::Array(arr), out);
        walk_body(&serde_json::Value::Array(subs), out);
    }
    let mut json_scopedecls: std::collections::HashMap<String, (Vec<String>, Vec<String>)> =
        std::collections::HashMap::new();
    if let Ok(v) = serde_json::from_str::<serde_json::Value>(a1) {
        fn_scopedecls_json(&v, &mut json_scopedecls);
    }
    let mut out_scopes = Vec::new();
    // vetoes only bite on int kinds (Go bans `intTyped`; floats/strings
    // are never C-typed from this verdict — float is its own domain)
    let is_int_kind = |n: &String| matches!(
        vt.get(n).map(String::as_str),
        Some("int" | "int32" | "int64" | "uint32" | "uint64")
    );
    // per-scope params first (decide needs the whole map): json_params,
    // else subs-carried params, exactly as emitted below.
    let mut scope_params: std::collections::HashMap<String, Vec<String>> =
        std::collections::HashMap::new();
    for scope in &scopes {
        let params = json_params.get(&scope.name).cloned().unwrap_or_default();
        // subs carry params in-IR; top-level Function nodes via the A1
        let params = if params.is_empty() {
            prog.subs
                .iter()
                .find(|s| s.name == scope.name)
                .map(|s| s.params.clone())
                .unwrap_or_default()
        } else {
            params
        };
        scope_params.insert(scope.name.clone(), params);
    }
    // Final declare decisions live in the core (shir::analyze_declares);
    // consumers render them, never reimplement the policy.
    let bigint_union: std::collections::HashSet<String> =
        homed.union(&i53).cloned().collect();
    let decisions = debashl::shir::analyze_declares(
        &scopes,
        &vt,
        &bigint_union,
        &scope_params,
        &json_scopedecls,
    );
    let decide_map: std::collections::HashMap<&str, &debashl::shir::ScopeDeclares> =
        decisions.iter().map(|d| (d.name.as_str(), d)).collect();
    for scope in &scopes {
        let params = scope_params.get(&scope.name).cloned().unwrap_or_default();
        let mut vars = serde_json::Map::new();
        let mut names: Vec<&String> = scope.assigned.iter().collect();
        names.sort();
        for n in names {
            let ty = vt.get(n).cloned().unwrap_or_else(|| "any".to_string());
            // exact decimals prefer the BigInt walk (the i128 walk wraps
            // past i64 — decimal strings carry any magnitude)
            let range = scope
                .bigranges
                .get(n)
                .map(|(lo, hi)| vec![lo.to_string(), hi.to_string()])
                .or_else(|| {
                    scope
                        .ranges
                        .get(n)
                        .map(|(lo, hi)| vec![lo.to_string(), hi.to_string()])
                });
            let width = scope.widths.get(n).cloned();
            let bigint = homed.contains(n) || i53.contains(n);
            let vetoed = scope.vetoed.contains(n) && is_int_kind(n);
            let declare = decide_map
                .get(scope.name.as_str())
                .and_then(|d| d.declares.iter().find(|v| v.name == *n))
                .map(|v| {
                    serde_json::json!({
                        "kind": v.kind,
                        "width": v.width,
                    })
                })
                .unwrap_or(serde_json::Value::Null);
            vars.insert(
                (*n).clone(),
                serde_json::json!({
                    "type": ty,
                    "range": range,
                    "width": width,
                    "bigint": bigint,
                    "vetoed": vetoed,
                    "declare": declare,
                }),
            );
        }
        let mut assigned_sorted = scope.assigned.clone();
        assigned_sorted.sort();
        let (sglobs, snonlocs) = json_scopedecls
            .get(&scope.name)
            .cloned()
            .unwrap_or_default();
        out_scopes.push(serde_json::json!({
            "name": scope.name,
            "assigned": assigned_sorted,
            "params": params,
            "globals": sglobs,
            "nonlocals": snonlocs,
            "vars": vars,
        }));
    }
    Ok(serde_json::json!({
        "mode": if python { "python" } else { "bash" },
        "scopes": out_scopes,
    })
    .to_string())
}

pub fn render(a1: &str, lang: &str) -> Result<String, String> {
    render_with_source(a1, lang, None)
}

/// True when the runtime is asked to lower to the GPU. `SH2_FB_GPU=0` wins;
/// `SH2_FB_GPU_HUD` / `SH2_FB_WSI` opt into GPU lowering too.
fn shader_gpu_mode() -> bool {
    if std::env::var("SH2_FB_GPU").map(|v| v == "0").unwrap_or(false) {
        return false;
    }
    ["SH2_FB_GPU", "SH2_FB_GPU_HUD", "SH2_FB_WSI"]
        .iter()
        .any(|k| std::env::var(k).map(|v| v != "0").unwrap_or(false))
}

/// Install the accepted `#@shader` region hints for a GLSL render. The
/// pragmas live in the shell SOURCE, so the report is computed from the
/// source file when the caller has one (an A1 from stdin has none). Only
/// under GPU lowering, and only for shader targets: an unmarked program's
/// emitted shader is byte-identical to before.
fn install_shader_hints(prog: &debashl::ir::IrProgram, kind: &str, source: Option<&str>) {
    debashl::shir_passes::shader_exact::clear_hints();
    if !matches!(kind, "glsl" | "glslv") || !shader_gpu_mode() {
        return;
    }
    let Some(path) = source else { return };
    let Ok(src) = std::fs::read_to_string(path) else { return };
    let report = debashl::shir_passes::shader_exact::analyze_src(&src, prog, true);
    debashl::shir_passes::shader_exact::set_hints(report.hints().clone());
}

/// [`render_with_source`] with the SOURCE FILE's name, so an fbdev-frame
/// refusal names `file:line` instead of only the line. Every sentence keeps
/// its line-only spelling when the caller has no file (A1 from stdin, a
/// synthesized program).
pub fn render_named(
    a1: &str,
    lang: &str,
    src_lang: Option<&str>,
    source: Option<&str>,
) -> Result<String, String> {
    debashl::shir::set_source_lang(src_lang);
    let r = render_ingested(a1, lang, source);
    debashl::shir::set_source_lang(None);
    r
}

/// [`render`] with the SOURCE language recorded — the pipeline's answer
/// to "what was this A1 lowered from?". A backend that carries a shell
/// exit-status register suppresses it when the source language has no
/// `$?` (see `debashl::shir::source_has_exit_status`); `None` keeps the
/// shell default, so every existing caller is unchanged.
pub fn render_with_source(a1: &str, lang: &str, src_lang: Option<&str>) -> Result<String, String> {
    render_named(a1, lang, src_lang, None)
}

fn render_ingested(a1: &str, lang: &str, source: Option<&str>) -> Result<String, String> {
    let mut t = PhaseTimer::new("ingest(dispatch)");
    let (prog, kind) = ingest(a1, lang)?;
    t.lap("ingress(ir)");
    let r = render_kind(&prog, &kind, a1, source);
    t.lap("backend");
    r
}

/// The backend dispatch: lowered A1 + canonical kind -> target source.
fn render_kind(
    prog: &debashl::ir::IrProgram,
    kind: &str,
    a1: &str,
    source: Option<&str>,
) -> Result<String, String> {
    // REFUSE > GUESS. `/dev/fb0` is a DEVICE, not a directory: a write the
    // fbdev-frame lift did not lower has no device primitive in a compiled
    // target, and emitting it would be an `open("/dev/fb0")` (or a shell-out
    // redirect) that fails only where the program runs. The C target keeps
    // its own `#error` inside the generated program; every other code target
    // refuses HERE, before any source is produced. `sh`/`fish`/`zsh` keep
    // shell semantics — writing the node at run time is what a shell does —
    // and `shir` is the intermediate contract, not a runnable target.
    if !matches!(kind, "c" | "sh" | "fish" | "zsh" | "shir") {
        let label = if kind == "estree" { "js" } else { kind };
        if let Some(e) =
            debashl::transforms::unlifted_write_refusal(&prog.stmts, &prog.stmt_lines, label, source)
        {
            return Err(e);
        }
    }
    install_shader_hints(&prog, kind, source);
    let target = match kind {
        "estree" => debashl::shir::shir_to_estree_json(&prog).map_err(|e| format!("estree: {e}"))?,
        "perl" => debashl::perl_generator_fixed::generate(&prog),
        "c" => debashl::c_backend::shir_to_c_named(&prog, source),
        "go" => debashl::go_backend::shir_to_go(&prog),
        "python" => debashl::python_backend::shir_to_python(&prog),
        "sh" => debashl::sh_backend::shir_to_sh(&prog)?,
        "java" => debashl::java_backend::shir_to_java(&prog)?,
        "rust" => debashl::rust_backend::shir_to_rust(&prog),
        "zig" => debashl::zig_backend::shir_to_zig(&prog),
        // A1 → idiomatic fish / zsh source (the shell-family renderers
        // copied from sh2perl/backends/{fish,zsh} into sh2perl/src). Both
        // refuse loudly (Err) on a construct with no faithful spelling, so
        // the page's target pane shows the refusal, never a half-render.
        "fish" => debashl::fish_backend::shir_to_fish(&prog)?,
        "zsh" => debashl::zsh_backend::shir_to_zsh(&prog)?,
        // A1 → GLSL ES 1.00 render fragment — the same options the
        // dedicated otranspilerl_glsl shell→shader entry uses (the
        // MIMEcroft bridges: frag_x/frag_y/vcolor/uv/tex/crack, putb
        // colour output), so frontend A1s render to shaders too. The
        // backend is the pure-computation subset — process/file/external
        // constructs render as /* TODO(unsupported) */ markers.
        "glsl" => debashl::glsl_backend::shir_to_glsl_opts(
            &prog,
            &debashl::glsl_backend::ShGlslOptions {
                es100: true,
                color_out: true,
                vert_out: false,
                tex_size: 32,
                max_view: 800, // the sh2runtime device canvas is fixed 800×600 (mediump gate)
            },
        ),
        // A1 → GLSL ES 1.00 render VERTEX (the other MIMEcroft stage —
        // `sh2glsl --vertex`; the ap_*/ucp_*/ucy_*/… bridges and the
        // vp_*/vc_*/vu_* outputs).
        "glslv" => debashl::glsl_backend::shir_to_glsl_opts(
            &prog,
            &debashl::glsl_backend::ShGlslOptions {
                es100: true,
                color_out: false,
                vert_out: true,
                tex_size: 32,
                max_view: 800, // the sh2runtime device canvas is 800×600
            },
        ),
        "shir" => return Ok(a1.to_string()),
        other => {
            return Err(format!("backend {other:?} not wired"));
        }
    };
    debashl::shir_passes::shader_exact::clear_hints();
    Ok(target)
}

/// The CONTRACT export for shell source — parse WITH lines and run the
/// full `ast_to_ir` pipeline (every worker transform + the A2 annotations
/// + stmt_lines), returning the PROGRAM rather than its JSON spelling.
/// `None` = shell parse failure (the caller decides how to report it).
/// `otranspilerl_shir` serialises this; `otranspilerl_transpile` feeds it
/// straight to [`render_exported_prog`], so the A1 pane and the target
/// pane are rendered from the SAME program.
pub fn shell_to_shir_export_prog(content: &str) -> Option<debashl::ir::IrProgram> {
    let (commands, lines) = debashl::Parser::new(content).parse_with_lines().ok()?;
    Some(debashl::shir::ast_to_ir_with_lines(&commands, &lines))
}

/// Render an already-exported program ([`shell_to_shir_export_prog`]'s
/// output) to `lang` — the ONE-SHOT pipeline: `ast_to_ir` ran the worker
/// transforms at export time, so this is the target's ingress half
/// ([`ingress_normalize`], the same passes `ingest` applies to frontend
/// A1) + the backend dispatch, with NO second JSON round-trip. The old
/// spell re-exported to JSON and re-ingested, which lost `stmt_lines`
/// and ran the target transforms a second time on top of `ast_to_ir`'s —
/// the two paths' panes differed on brace lists and dead stores.
pub fn render_exported_prog(
    prog: &debashl::ir::IrProgram,
    lang: &str,
    src_lang: Option<&str>,
) -> Result<String, String> {
    let kind = canonical_kind(lang)?;
    // The "shir" target IS the contract: hand the export back verbatim
    // (the old pipeline returned the A1 text it received, so the
    // normalisation passes below must not reach this arm).
    if kind == "shir" {
        return Ok(debashl::shir_json::shir_to_shir_json(prog));
    }
    let mut prog = prog.clone();
    debashl::shir::set_source_lang(src_lang);
    let r = (|| {
        ingress_normalize(&mut prog, &kind);
        // render_kind's "shir" arm wants the A1 text and every other arm
        // ignores it — and that arm just returned above.
        let a1 = debashl::shir_json::shir_to_shir_json(&prog);
        render_kind(&prog, &kind, &a1, None)
    })();
    debashl::shir::set_source_lang(None);
    r
}

fn read_stdin() -> Result<String, String> {
    let mut s = String::new();
    std::io::Read::read_to_string(&mut std::io::stdin(), &mut s)
        .map_err(|e| format!("stdin: {e}"))?;
    Ok(s)
}

fn abs_path(src: &str) -> String {
    let p = Path::new(src);
    if p.is_absolute() {
        return src.to_string();
    }
    match std::env::current_dir() {
        Ok(cwd) => cwd.join(p).to_string_lossy().into_owned(),
        Err(_) => src.to_string(),
    }
}

/// Emit the neutral A1 for a source file, mirroring the Go wrapper's
/// `emitA1`: `-` or `shir` sources read the A1 verbatim; known non-shell
/// languages spawn their frontend; everything else is shell, handled
/// in-process.
pub fn shir_from(root: &Path, src: &str, src_lang: &str) -> Result<String, String> {
    if src == "-" || src_lang == "shir" {
        return if src == "-" {
            read_stdin()
        } else {
            std::fs::read_to_string(src).map_err(|e| format!("read {src}: {e}"))
        };
    }
    if let Some((_, fe)) = SOURCES
        .iter()
        .find(|(ext, _)| *ext == format!(".{src_lang}").as_str())
    {
        let exe = root.join(fe);
        // Build the rust frontend on first use (cargo, not go).
        if fe.contains("rust-frontend") && !exe.exists() {
            let proj_dir = exe.parent().and_then(|p| p.parent()).and_then(|p| p.parent()).unwrap();
            let status = std::process::Command::new("cargo")
                .args(["build", "--offline", "--release"])
                .current_dir(proj_dir)
                .status();
            if !status.map(|s| s.success()).unwrap_or(false) || !exe.exists() {
                return Err(format!("building {} on first use failed", fe));
            }
        }
        let abs = abs_path(src);
        let out = run_process(&exe, &["--shir", &abs, "--raw"], &[])?;
        return Ok(String::from_utf8_lossy(&out).into_owned());
    }
    // shell (and unknown source langs): the core, in-process.
    let content = read_source(src)?;
    // REFUSE > GUESS, decided at the SOURCE. The A1 round-trip folds some
    // unlifted producers (`printf '%d'` becomes one computed-text
    // WriteFile, `a && b` leaves the redirect on a statement), so a check on
    // the ingested IR can only say "a statement". Here the construct is
    // still visible. Only a program that names the device node pays for the
    // second lowering; `c` refuses inside its generated program, and the
    // shell-family targets keep the node (writing it is what a shell does).
    if content.contains("/dev/fb0") {
        if let Some(t) = debashl::transforms::target() {
            let kind = canonical_kind(&t).unwrap_or(t.clone());
            if !matches!(kind.as_str(), "c" | "sh" | "fish" | "zsh" | "shir") {
                let shown = if kind == "estree" { "js" } else { kind.as_str() };
                if let Ok((commands, lines)) = debashl::Parser::new(&content).parse_with_lines() {
                    let prog = debashl::shir::ast_to_ir_with_lines(&commands, &lines);
                    if let Some(e) = debashl::transforms::unlifted_write_refusal(
                        &prog.stmts,
                        &prog.stmt_lines,
                        shown,
                        Some(src),
                    ) {
                        return Err(e);
                    }
                }
            }
        }
    }
    Ok(shell_to_shir(&content))
}

/// Full pipeline: source file → A1 → target source.
pub fn transpile(root: &Path, src: &str, src_lang: &str, tgt_lang: &str) -> Result<String, String> {
    let a1 = shir_from(root, src, src_lang)?;
    // A file named on the command line gives refusals a `file:line`; stdin
    // and literal snippets stay line-only.
    let named = if src == "-" { None } else { Some(src) };
    render_named(&a1, tgt_lang, Some(src_lang), named)
}

// ── CLI ───────────────────────────────────────────────────────────────

const USAGE: &str = "otranspiler <input> [<output>] [flags]
  input  file.{py,c,pl,sh,zsh,fish,go,bat,rs,shir}   (no ext = sh; - = A1 from stdin)
  output {-,file}.{c,js,pl,sh,go,rs,zig,java,py,shir}  (no ext = sh; - = stdout)
  --source-lang L   force the source language
  --target L        force the target language
  --run             JS target: execute via the estree runner
  --library         JS target: emit an importable ES module instead of a
                    runnable script — top-level driver statements (calls,
                    prints, loops) are dropped, `import { sh2 }` is
                    prepended, and each function define (any shape:
                    `function f`, `const f = arrow`, `f = arrow`, legacy
                    `__fn_f`) is exported under its source name. Write to a .mjs file and
                    `import { all_factors } from './t86.mjs'`. Refuses to
                    combine with --run and with non-JS targets.
                    NOTE: exported functions keep their runtime guards
                    (no call-site range specialization — external callers
                    are unprovable, so `Number(p1) || 0` stays). Calls are
                    exact within Number semantics; out-of-range inputs
                    round per Number() (t86's all_factors('9007199254740993')
                    factors the rounded even value). BigInt-homed functions
                    (t89's) are exact for arbitrary magnitude.
  --runtime M       Rust target: `inline` (default) or `module` (body-only
                    main.rs + src/sh2rt.rs). Used with --cargo-dir.
  --cargo-dir DIR   Rust target: also write a buildable cargo project —
                    DIR/Cargo.toml + DIR/src/main.rs. Generated programs are
                    single files with no way to link a crate; the manifest
                    declares `regex` only for programs whose `__sh_regex`
                    helper uses it (bash `=~`). Everything else stays a
                    dependency-free file that plain `rustc` still compiles.
  --regex-engine E  Rust target: which engine backs `=~` (default `rust`).
                    `rust` uses the `regex` crate — fast, Unicode, but
                    Perl-flavoured: `\\d` is a digit class where bash reads a
                    literal `d`. `posix` uses `revera`: POSIX ERE, so
                    alternation is leftmost-longest and bracket classes are
                    POSIX's, which is what bash's glibc `=~` means. The posix
                    engine is bigger (embedded locale data) and its crate must
                    be fetched once.
  --hud-report      list functions that are pure HUD producers (fb_rect/
                    fb_overlay/… only, no shared state) and refused HUD
                    emitters with the reason; then exit. The C renderer can
                    record the accepted ones on a worker HUD buffer under
                    SH2_HUD_THREAD=1.
  --shader-report   print the `#@shader` exactness-contract report and exit:
                    each region's effective mode/precision, where it was
                    inherited from, and any refused/fallback/downgraded
                    region. GPU-mode verdicts need SH2_FB_GPU=1; device
                    caps come from SH2_SHADER_CAPS=int64,float64.
                    Pragmas: #@shader exact | approx=f32|f64|i32 |
                    approx=fixed:Qm.n | fallback=cpu | default …
  --shir            output the raw A1 contract (same as output ext .shir)
  --raw             with --shir: the byte-equality oracle path (shell →
                    ast_to_ir → shir_to_shir_json, no stmt_lines; the old
                    `debashc --shir F --raw` contract — no trailing newline)
  --embed-perl      Perl target: render an EMBEDDABLE fragment (purify design,
                    PLAN §10) — no preamble/exit; fragment on stdout,
                    REQUIRED/REFUSE diagnostics on stderr
  --literal         treat <input> as literal source text, never as a filename
                    (single-word snippets like `ls` would otherwise hit the
                    file heuristic)
  --scope-vars a,b,c  embed: names the host program declares in the
                    enclosing scope (reused as bare `$x`)
  --backtick        embed: Perl-qx semantics (preserve trailing newlines)
  --english         embed: emit English.pm names instead of $/ $! $@
  --fil-c           C target: Fil-C-safe output — string-typed sh2.* stubs
                    (no integer-to-pointer casts or dereferences); inline
                    asm is left in the output for Fil-C to handle.
                    Also SH2_FIL_C=1.
  --true64          exact 64-bit bash arithmetic (see docs/true64.md);
                    --bigint = the same plus bignum-source semantics
  -O0               no optimization (faithful, verbose: true64 BigInt)
  -Og               human-readable output (DEFAULT): plain JS Number
                    arithmetic, no BigInt wrapping, no dual loops
  -Os               like -Og but size-oriented: constant-fold literal
                    arithmetic (`1 + 2` -> `3`); the output no longer
                    mirrors the input expression-for-expression
  -O3               normal speed optimizations: i53/BigInt dual loops on
                    JS (fast Number arm + exact BigInt arm), i64 hot
                    accumulator chains homed in BigInt64Array slots
  -O4               -O3 plus autoshaderization (JS target only): compute
                    loops are emitted in a shader-offloadable form";

/// Run the full CLI for an explicitly-located workspace root, writing to
/// the provided stdout/stderr sinks. Returns the process exit code.
pub fn cli_at(
    root: &Path,
    args: &[String],
    stdout: &mut dyn std::io::Write,
    stderr: &mut dyn std::io::Write,
) -> i32 {
    // Configuration refusals are reported before any cache lookup: a cached
    // render runs no transform, so the retired-spelling diagnostic must not
    // depend on whether this compile hits the cache.
    for diag in debashl::transforms::retired_selection_diagnostics() {
        let _ = writeln!(stderr, "{diag}");
    }
    let mut force_src = String::new();
    let mut force_tgt = String::new();
    let mut do_run = false;
    let mut do_library = false;
    let mut embed = false;
    let mut literal = false;

    // --hud-report: print the pure-HUD-producer verdicts (the
    // `hud-threadable` analysis) and exit without rendering.
    let mut hud_report = false;
    // --shader-report: print the `#@shader` exactness-contract report and
    // exit without rendering.
    let mut shader_report = false;
    // --fil-c: C target emits Fil-C-safe code (see c_backend::fil_c_mode).
    let mut fil_c = false;

    // --analyze: dump static-analysis facts as JSON (py2cy.js input).
    // None = off; Some(true) = Python reading, Some(false) = bash.
    let mut analyze: Option<bool> = None;
    let mut raw = false;
    // --cargo-dir DIR: write a cargo project (manifest + src/main.rs) for a
    // rendered Rust program. None = the historical single-file stdout path.
    let mut cargo_dir: Option<String> = None;
    // --runtime inline|module: Rust target only. `module` emits body-only
    // src/main.rs plus src/sh2rt.rs (opt-in runtime module). Default inline.
    let mut runtime_mode: String = String::from("inline");
    // --regex-engine rust|posix: which engine backs `__sh_regex`. Per render,
    // restored immediately after, because test harnesses call this in-process.
    let mut regex_engine = String::from("rust");
    let mut embed_opts = EmbedOpts::default();
    let mut positional: Vec<String> = Vec::new();
    // Optimization level (-O0/-Og/-O3/-O4). None = no -O flag given →
    // the default (-Og, human-readable).
    #[derive(Clone, Copy, PartialEq)]
    enum OptLevel {
        O0,
        Og,
        Os,
        O3,
        O4,
    }
    let mut opt_level: Option<OptLevel> = None;
    // An explicit --true64/--no-true64 wins over the -O level's arithmetic
    // mode (and over the default).
    let mut true64_explicit: Option<bool> = None;

    let mut i = 0;
    while i < args.len() {
        let a = &args[i];
        match a.as_str() {
            "-h" | "--help" => {
                let _ = writeln!(stderr, "{USAGE}");
                return 0;
            }
            "--run" => do_run = true,
            "--library" => do_library = true,
            "--shir" => force_tgt = "shir".into(),
            // byte-equality oracle mode (the deleted CLI layer's
            // `--shir FILE --raw`): shell-parse → ast_to_ir_raw →
            // shir_to_shir_json_raw — no stmt_lines, no optimizations.
            "--raw" => raw = true,
            "--embed-perl" => {
                embed = true;
                force_tgt = "perl".into();
            }
            "--literal" => literal = true,

            "--hud-report" => hud_report = true,
            "--shader-report" => shader_report = true,
            "--fil-c" => fil_c = true,

            "--analyze" => analyze = Some(true),
            s if s == "--analyze=bash" || s == "--analyze=python" => {
                analyze = Some(s == "--analyze=python");
            }
            "--scope-vars" => {
                if i + 1 < args.len() {
                    embed_opts.host_scope = args[i + 1]
                        .split(',')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .collect();
                    i += 1;
                }
            }
            s if s.starts_with("--scope-vars=") => {
                embed_opts.host_scope = s["--scope-vars=".len()..]
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
            }
            "--cargo-dir" => {
                if i + 1 < args.len() {
                    cargo_dir = Some(args[i + 1].clone());
                    i += 1;
                }
            }
            s if s.starts_with("--cargo-dir=") => {
                cargo_dir = Some(s["--cargo-dir=".len()..].to_string());
            }
            "--runtime" => {
                if i + 1 < args.len() {
                    runtime_mode = args[i + 1].clone();
                    i += 1;
                }
            }
            s if s.starts_with("--runtime=") => {
                runtime_mode = s["--runtime=".len()..].to_string();
            }
            "--regex-engine" => {
                if i + 1 < args.len() {
                    regex_engine = args[i + 1].clone();
                    i += 1;
                }
            }
            s if s.starts_with("--regex-engine=") => {
                regex_engine = s["--regex-engine=".len()..].to_string();
            }
            "--backtick" => embed_opts.backtick = true,
            "--english" => embed_opts.english = true,
            // true64 (bash is int64-wrapped; exact i64 homes for the wide
            // vars) and --bigint (bignum-language sources — a superset of
            // true64). DEFAULT-ON for shell input (docs/arith-homes.md:
            // the faithful default — f64 was the known divergence); the
            // gate evidence: 32/32 differing corpus files
            // execute-equivalent with the flag on, estree 551/552 both
            // modes. SH2_TRUE64=0 restores the old Number(f64) default
            // (bisecting "is it the true64 homes or the lowering").
            "--true64" | "--bigint" => {
                true64_explicit = Some(true);
                debashl::shir::set_true64(true);
            }
            "--no-true64" => {
                true64_explicit = Some(false);
                debashl::shir::set_true64(false);
            }
            "-O0" => opt_level = Some(OptLevel::O0),
            "-Og" => opt_level = Some(OptLevel::Og),
            "-Os" => opt_level = Some(OptLevel::Os),
            "-O3" => opt_level = Some(OptLevel::O3),
            "-O4" => opt_level = Some(OptLevel::O4),
            "--source-lang" => {
                if i + 1 < args.len() {
                    force_src = args[i + 1].clone();
                    i += 1;
                }
            }
            "--target" => {
                if i + 1 < args.len() {
                    force_tgt = args[i + 1].clone();
                    i += 1;
                }
            }
            s if s.starts_with("--source-lang=") => {
                force_src = s["--source-lang=".len()..].to_string();
            }
            s if s.starts_with("--target=") => {
                force_tgt = s["--target=".len()..].to_string();
            }
            _ => positional.push(a.clone()),
        }
        i += 1;
    }

    // Optimization level → arithmetic/dual/slot profile. An explicit
    // --true64/--no-true64 wins over the -O level's arithmetic mode.
    // With no -O flag and no explicit true64 flag, the default is -Og
    // (human-readable plain JS Number arithmetic, no dual loops, no
    // slots). SH2_TRUE64=1 still opts into the faithful true64 baseline
    // (BigInt everywhere) for the corpus gates that need exact 64-bit
    // bash arithmetic.
    if let Some(level) = opt_level {
        match level {
            OptLevel::O0 => {
                // faithful, verbose: true64 (BigInt everywhere), no dual
                // loops, no slots — the historical default.
                debashl::shir::set_true64(true);
                debashl::shir::set_dual_loops(Some(false));
                debashl::shir::set_slots_enabled(false);
                debashl::shir::set_split_sets(Some(false));
            }
            OptLevel::Og => {
                // human-readable: plain JS Number arithmetic, no BigInt
                // wrapping, no dual loops, no slots.
                debashl::shir::set_true64(false);
                debashl::shir::set_dual_loops(Some(false));
                debashl::shir::set_slots_enabled(false);
                debashl::shir::set_split_sets(Some(false));
                debashl::shir::set_size_opt(false);
            }
            OptLevel::Os => {
                // size: like -Og (readable arithmetic, no BigInt/slots)
                // but allow the shrinking constant fold (`1 + 2` → `3`).
                debashl::shir::set_true64(false);
                debashl::shir::set_dual_loops(Some(false));
                debashl::shir::set_slots_enabled(false);
                debashl::shir::set_split_sets(Some(false));
                debashl::shir::set_size_opt(true);
            }
            OptLevel::O3 | OptLevel::O4 => {
                // normal speed: i53/BigInt dual loops on JS (fast Number
                // arm + exact BigInt arm), i64 hot accumulator chains
                // homed in BigInt64Array slots (the int-array trick),
                // and split-set union (small ∪ big partitions) for
                // `set[int]`.
                debashl::shir::set_true64(false);
                debashl::shir::set_dual_loops(Some(true));
                debashl::shir::set_slots_enabled(true);
                debashl::shir::set_split_sets(Some(true));
                // -O3/-O4 are speed levels; they accept the shrinking
                // literal fold too (a folded constant is never slower).
                debashl::shir::set_size_opt(true);
            }
        }
        // -O4 adds autoshaderization (JS target only): compute loops are
        // emitted in a shader-offloadable form via sh2.shaderize.
        if level == OptLevel::O4 {
            debashl::shir::set_shaderize_enabled(true);
        }
    }
    if let Some(t64) = true64_explicit {
        debashl::shir::set_true64(t64);
    }
    if opt_level.is_none() && true64_explicit.is_none() {
        let t64_default = std::env::var("SH2_TRUE64")
            .map(|v| v != "0")
            .unwrap_or(false);
        debashl::shir::set_true64(t64_default);
        debashl::shir::set_dual_loops(Some(false));
        debashl::shir::set_slots_enabled(false);
        debashl::shir::set_split_sets(Some(false));
    }
    if positional.is_empty() {
        let _ = writeln!(stderr, "{USAGE}");
        return 2;
    }
    let input = positional[0].clone();
    let output = positional.get(1).cloned().unwrap_or_default();

    let raw_src_lang = if literal {
        // --literal treats the positional argument as source text, not a
        // filename, so its extension must not select (or reject) a language.
        "sh".to_string()
    } else if force_src.is_empty() {
        lang_of(&input).to_string()
    } else {
        force_src.clone()
    };
    let src_lang = match normalize_source_lang(&raw_src_lang) {
        Ok(s) => s,
        Err(e) => {
            let _ = writeln!(stderr, "otranspiler: {e}");
            return 1;
        }
    };
    let tgt_lang = if force_tgt.is_empty() {
        if output.is_empty() {
            "js".to_string()
        } else {
            lang_of(&output).to_string()
        }
    } else {
        force_tgt.clone()
    };
    // Resolve the target NOW so an unknown target fails before any source is
    // read/rendered, and so option checks below see aliases (`python`, `rust`,
    // `perl`, ...) through one canonical kind.
    let tgt_kind = match canonical_kind(&tgt_lang) {
        Ok(k) => k,
        Err(e) => {
            let _ = writeln!(stderr, "otranspiler: {e}");
            return 1;
        }
    };
    // Validate option combinations before any dispatch branch. Several of
    // these used to be ignored on the direct estree/js path (silently
    // accepting `--library --run`, `--cargo-dir` on js, etc.).
    if regex_engine != "rust" && regex_engine != "posix" {
        let _ = writeln!(
            stderr,
            "otranspiler: --regex-engine must be `rust` or `posix` (got `{regex_engine}`)"
        );
        return 1;
    }
    if runtime_mode != "inline" && runtime_mode != "module" {
        let _ = writeln!(
            stderr,
            "otranspiler: --runtime must be `inline` or `module` (got `{runtime_mode}`)"
        );
        return 1;
    }
    if runtime_mode == "module" && tgt_kind != "rust" {
        let _ = writeln!(
            stderr,
            "otranspiler: --runtime module is only supported for --target rs"
        );
        return 1;
    }
    if fil_c && tgt_kind != "c" {
        let _ = writeln!(
            stderr,
            "otranspiler: --fil-c is only supported for --target c"
        );
        return 1;
    }
    if do_library && tgt_lang != "js" {
        let _ = writeln!(
            stderr,
            "otranspiler: --library is only supported for --target js"
        );
        return 1;
    }
    if do_library && do_run {
        let _ = writeln!(
            stderr,
            "otranspiler: --library and --run are mutually exclusive (a library has no driver to execute)"
        );
        return 1;
    }
    if do_run && tgt_lang != "js" {
        let _ = writeln!(
            stderr,
            "otranspiler: --run is only supported for --target js"
        );
        return 1;
    }
    if cargo_dir.is_some() && tgt_kind != "rust" {
        let _ = writeln!(
            stderr,
            "otranspiler: --cargo-dir is only supported for --target rs"
        );
        return 1;
    }
    // Per-backend transform selection (PLAN §11.12): record the target so
    // `transforms::apply` can filter backend-specific transforms. The
    // thread-local lives for this CLI invocation; unset = every transform
    // applies (the historical default), so non-CLI entry points (render,
    // transpile, the estree worker) are unaffected.
    debashl::transforms::set_target(Some(&tgt_lang));

    if hud_report {
        // The `hud-threadable` analysis: which functions are PURE HUD
        // producers (safe to record on a worker HUD buffer), and which
        // HUD emitters are refused and why. Report-only: no render.
        let a1 = match shir_from(root, &input, &src_lang) {
            Ok(a1) => a1,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        let prog = match debashl::shir_json_in::shir_json_to_ir(&a1) {
            Ok(p) => p,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: hud-report: {e}");
                return 1;
            }
        };
        let (mut only, mut refused) = (0usize, 0usize);
        for (name, v) in debashl::transforms::hud_threadable::candidate_report(&prog.stmts) {
            match v {
                debashl::transforms::hud_threadable::HudVerdict::HudOnly => {
                    let _ = writeln!(stdout, "HUD_ONLY {name}");
                    only += 1;
                }
                debashl::transforms::hud_threadable::HudVerdict::Refused(why) => {
                    let _ = writeln!(stdout, "HUD_REFUSED {name}: {}", why.join("; "));
                    refused += 1;
                }
                debashl::transforms::hud_threadable::HudVerdict::PureHelper => {}
            }
        }
        let _ = writeln!(stdout, "HUD_ONLY={only} HUD_REFUSED={refused}");
        return 0;
    }

    if shader_report {
        // The `#@shader` exactness contract: which regions are exact, which
        // are approximate (and at what precision), where each mode was
        // inherited from, and what must stay on the CPU. Report-only.
        let a1 = match shir_from(root, &input, &src_lang) {
            Ok(a1) => a1,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        let prog = match debashl::shir_json_in::shir_json_to_ir(&a1) {
            Ok(p) => p,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: shader-report: {e}");
                return 1;
            }
        };
        let src = match read_source(&input) {
            Ok(s) => s,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: shader-report: {e}");
                return 1;
            }
        };
        let report = debashl::shir_passes::shader_exact::analyze_src(
            &src,
            &prog,
            shader_gpu_mode(),
        );
        for line in report.lines() {
            let _ = writeln!(stdout, "{line}");
        }
        return 0;
    }

    if embed {
        // embed profile: snippet A1 → embeddable Perl fragment. Fragment on
        // stdout (splice-clean); REQUIRED/REFUSE diagnostics on stderr so
        // the caller (harvester/splice engine) can gate and fall back.
        let a1 = if literal {
            Ok(shell_to_shir(&input))
        } else {
            shir_from(root, &input, &src_lang)
        };
        let a1 = match a1 {
            Ok(a1) => a1,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        let res = match render_embed(&a1, &embed_opts) {
            Ok(res) => res,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        for r in &res.refusals {
            let _ = writeln!(stderr, "REFUSE: {r}");
        }
        if !res.required_host_bindings.is_empty() {
            let _ = writeln!(
                stderr,
                "REQUIRED: {}",
                res.required_host_bindings.join(",")
            );
        }
        return write_out(stdout, stderr, &output, res.fragment.as_bytes());
    }

    if tgt_lang == "shir" {
        // emit the neutral A1: run the frontend (or pass .shir input through)
        // `--raw`: the byte-equality oracle path — in-process shell sources
        // (src_lang `sh` or unknown → the core parser) take the FULL
        // pipeline with no stmt_lines (the deleted CLI layer's
        // `export_shir(raw=true)` — see shell_to_shir_contract).
        // Frontend-source langs (.py/.go/…) ignore it: their binaries own
        // their emit.
        if raw && src_lang == "sh" {
            let content = match read_source(&input) {
                Ok(c) => c,
                Err(e) => {
                    let _ = writeln!(stderr, "otranspiler: {e}");
                    return 1;
                }
            };
            return write_out(stdout, stderr, &output, shell_to_shir_contract(&content).as_bytes());
        }
        let a1 = match shir_from(root, &input, &src_lang) {
            Ok(a1) => a1,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        return write_out(stdout, stderr, &output, a1.as_bytes());
    }

    if let Some(python) = analyze {
        // static-analysis facts as JSON: A1 in (frontend contract —
        // py-sh-go --shir --raw for Python), facts out. Stdout stays
        // JSON-clean; diagnostics go to stderr.
        let a1 = match shir_from(root, &input, &src_lang) {
            Ok(a1) => a1,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        return match crate::analyze(&a1, python) {
            Ok(facts) => write_out(stdout, stderr, &output, facts.as_bytes()),
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                1
            }
        };
    }

    // ESTree parity with the OLD CLI's DIRECT path: the corpus baseline
    // (`file --estree`) is ast_to_ir → shir_to_estree_json with NO shIR
    // JSON round-trip — even the old --shir-in-estree round-trip differs
    // from it. For shell sources, replicate the direct path exactly
    // (byte-marked reads; parse error → the process.exit(2) fallback).
    // `--target js` takes the same direct path, then prints REAL
    // JavaScript via the estree-gen printer (the estree_json_to_js fold).
    if (tgt_lang == "estree" || tgt_lang == "js") && src_lang == "sh" && input != "-" {
        let content = match read_source(&input) {
            Ok(c) => c,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        };
        let (commands, lines) = match debashl::Parser::new(&content).parse_with_lines() {
            Ok(c) => c,
            Err(e) => {
                if do_library {
                    let _ = writeln!(
                        stderr,
                        "otranspiler: cannot build --library from unparseable shell source: {e}"
                    );
                    return 1;
                }
                let fallback = parse_error_estree_fallback();
                if tgt_lang == "js" && do_run {
                    return run_estree(root, &input, fallback.as_bytes(), stderr);
                }
                return if tgt_lang == "js" {
                    match estree_json_to_js(root, &fallback) {
                        Ok(js) => write_out(stdout, stderr, &output, js.as_bytes()),
                        Err(e) => {
                            let _ = writeln!(stderr, "otranspiler: {e}");
                            1
                        }
                    }
                } else {
                    write_out(stdout, stderr, &output, fallback.as_bytes())
                };
            }
        };
        // The device-write refusal names the parser's source line, so the
        // js/estree path keeps the per-statement lines too.
        if content.contains("/dev/fb0") {
            let prog = debashl::shir::ast_to_ir_with_lines(&commands, &lines);
            if let Some(e) = debashl::transforms::unlifted_write_refusal(
                &prog.stmts,
                &prog.stmt_lines,
                "js",
                Some(&input),
            ) {
                let _ = writeln!(stderr, "otranspiler: {e}");
                return 1;
            }
        }
        let estree_json = match debashl::estree::ast_to_estree_json(&commands) {
            Ok(json) => json,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: estree: {e}");
                return 1;
            }
        };
        if tgt_lang == "js" && do_run {
            return run_estree(root, &input, estree_json.as_bytes(), stderr);
        }
        if tgt_lang == "js" {
            let src_json = if do_library {
                match apply_library(root, &estree_json) {
                    Ok(lib) => lib,
                    Err(e) => {
                        let _ = writeln!(stderr, "otranspiler: {e}");
                        return 1;
                    }
                }
            } else {
                estree_json
            };
            return match estree_json_to_js(root, &src_json) {
                Ok(js) => write_out(stdout, stderr, &output, js.as_bytes()),
                Err(e) => {
                    let _ = writeln!(stderr, "otranspiler: {e}");
                    1
                }
            };
        }
        return write_out(stdout, stderr, &output, estree_json.as_bytes());
                    }
                }
            } else {
                estree_json
            };
            return match estree_json_to_js(root, &src_json) {
                Ok(js) => write_out(stdout, stderr, &output, js.as_bytes()),
                Err(e) => {
                    let _ = writeln!(stderr, "otranspiler: {e}");
                    1
                }
            };
        }
        return write_out(stdout, stderr, &output, estree_json.as_bytes());
    }

    // the pipeline: A1 -> the target backend -> output
    let a1 = match shir_from(root, &input, &src_lang) {
        Ok(a1) => a1,
        Err(e) => {
            let _ = writeln!(stderr, "otranspiler: {e}");
            return 1;
        }
    };
    // Shell parse-error handling. Targets with a bash-parity exit-2 program
    // keep that fallback; all other targets fail cleanly (non-zero + a
    // diagnostic, no output) instead of rendering an empty program that exits
    // 0 where the shell source was a syntax error.
    if src_lang == "sh" {
        if let Ok(content) = read_source(&input) {
            if let Err(e) = debashl::Parser::new(&content).parse() {
                match tgt_kind.as_str() {
                    "estree" if tgt_lang == "js" || tgt_lang == "estree" => {
                        return write_out(
                            stdout,
                            stderr,
                            &output,
                            parse_error_estree_fallback().as_bytes(),
                        );
                    }
                    "perl" => {
                        return write_out(
                            stdout,
                            stderr,
                            &output,
                            parse_error_perl_fallback(&e.to_string()).as_bytes(),
                        );
                    }
                    "python" => {
                        return write_out(
                            stdout,
                            stderr,
                            &output,
                            parse_error_python_fallback(&e.to_string()).as_bytes(),
                        );
                    }
                    "rust" => {
                        let fb = parse_error_rust_fallback(&e.to_string());
                        if let Some(dir) = cargo_dir.as_deref() {
                            if let Err(e) = write_cargo_project(Path::new(dir), &fb, &runtime_mode) {
                                let _ = writeln!(stderr, "otranspiler: --cargo-dir: {e}");
                                return 1;
                            }
                        }
                        return write_out(stdout, stderr, &output, fb.as_bytes());
                    }
                    _ => {
                        let _ = writeln!(stderr, "otranspiler: shell parse error: {e}");
                        return 1;
                    }
                }
            }
        }
    }
    // `--library` exports the functions, so an external caller could pass
    // any argument — the interprocedural param-range analysis (drop the
    // `|| 0` NaN/zero normalizer) is unsound for exported functions. Set
    // an env var the ESTree pipeline checks to disable it.
    let lib_guard = if do_library {
        std::env::set_var("SH2_LIBRARY", "1");
        true
    } else {
        false
    };
    debashl::rust_backend::set_regex_engine_posix(regex_engine == "posix");

    let named = if input == "-" { None } else { Some(input.as_str()) };
    debashl::c_backend::set_fil_c(fil_c);
    let rendered = render_named(&a1, &tgt_lang, Some(&src_lang), named);
    debashl::c_backend::set_fil_c(false);

    debashl::rust_backend::set_regex_engine_posix(false);
    let out = match rendered {
        Ok(out) => out,
        Err(e) => {
            let _ = writeln!(stderr, "otranspiler: {e}");
            return 1;
        }
    };
    if lib_guard {
        std::env::remove_var("SH2_LIBRARY");
    }

    if do_library && tgt_lang != "js" {
        let _ = writeln!(
            stderr,
            "otranspiler: --library is only supported for --target js"
        );
        return 1;
    }
    if do_library && do_run {
        let _ = writeln!(
            stderr,
            "otranspiler: --library and --run are mutually exclusive (a library has no driver to execute)"
        );
        return 1;
    }
    if tgt_lang == "js" && do_run {
        return run_estree(root, &input, out.as_bytes(), stderr);
    }
    // `--target js` (no --run): the ESTree JSON printed as REAL JavaScript
    // source via the vendored estree-gen.mjs printer (the old CLI's
    // `estree_json_to_js` fold — node subprocess, converter path from the
    // workspace root; SH2_ESTREE_CONVERTER overrides it).
    if tgt_lang == "js" {
        let js_src = if do_library {
            match apply_library(root, &out) {
                Ok(lib) => lib,
                Err(e) => {
                    let _ = writeln!(stderr, "otranspiler: {e}");
                    return 1;
                }
            }
        } else {
            out
        };
        return match estree_json_to_js(root, &js_src) {
            Ok(js) => write_out(stdout, stderr, &output, js.as_bytes()),
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler: {e}");
                1
            }
        };
    }
    if let Some(dir) = cargo_dir.as_deref() {
        if let Err(e) = write_cargo_project(Path::new(dir), &out, &runtime_mode) {
            let _ = writeln!(stderr, "otranspiler: --cargo-dir: {e}");
            return 1;
        }
    }
    write_out(stdout, stderr, &output, out.as_bytes())
}

/// `--cargo-dir`: write a buildable Cargo project for a rendered Rust
/// program (`Cargo.toml` + `src/main.rs`, which is cargo's default binary
/// path). See `debashl::rust_backend::cargo_manifest` for which
/// dependencies — if any — the manifest declares.
fn write_cargo_project(dir: &Path, rendered: &str, runtime: &str) -> std::io::Result<()> {
    std::fs::create_dir_all(dir.join("src"))?;
    if runtime == "module" {
        let (rt, main) = debashl::rust_backend::split_runtime_module(rendered);
        std::fs::write(dir.join("src/sh2rt.rs"), rt)?;
        std::fs::write(dir.join("src/main.rs"), main)?;
    } else {
        std::fs::write(dir.join("src/main.rs"), rendered)?;
    }
    std::fs::write(
        dir.join("Cargo.toml"),
        debashl::rust_backend::cargo_manifest(rendered),
    )?;
    Ok(())
}

/// `--library` (JS target only): reshape the rendered ESTree program into
/// an importable ES module. The emitter's top-level body is a `let` header
/// (bindings + `__fn_` placeholders), the function defines (any shape:
/// `function f`, `const f = arrow`, `f = arrow` onto a prologue `let`,
/// legacy `__fn_f = …`), and the driver (calls, prints, loops). A library
/// keeps the header and the defines, drops the driver, prepends
/// `import { sh2 } from "<workspace>/harness/sh2-namespace.mjs"`, and
/// appends `export { f, … }` (the legacy `__fn_<name>` rule strips to the
/// source name; non-identifier suffixes export bare). Caveats, documented in `--help`: functions close over
/// the header inits (driver-computed state is NOT included), the import
/// path is machine-local (retarget it when publishing), and exported
/// functions keep their runtime guards (no call-site specialization —
/// external inputs are unprovable, so the interprocedural param-range
/// analysis is disabled for libraries).
fn apply_library(root: &Path, estree_json: &str) -> Result<String, String> {
    let mut v: serde_json::Value = serde_json::from_str(estree_json)
        .map_err(|e| format!("--library: ESTree JSON parse: {e}"))?;
    let body = v
        .get_mut("body")
        .and_then(|b| b.as_array_mut())
        .ok_or_else(|| "--library: ESTree Program has no body array".to_string())?;
    let mut kept = Vec::new();
    // (local binding, exported name), deduped below. Defines are
    // detected by SHAPE, not by the `__fn_` prefix: param-lift emission
    // varies (`function f`, `const f = arrow`, `f = arrow` with a
    // prologue `let`, legacy `__fn_f = …`) and the library must survive
    // all of them.
    let mut fns: Vec<(String, String)> = Vec::new();
    fn ident_name(v: &serde_json::Value) -> Option<&str> {
        if v.get("type").and_then(|t| t.as_str()) == Some("Identifier") {
            v.get("name").and_then(|n| n.as_str())
        } else {
            None
        }
    }
    fn is_fn_value(v: &serde_json::Value) -> bool {
        matches!(
            v.get("type").and_then(|t| t.as_str()),
            Some("ArrowFunctionExpression") | Some("FunctionExpression")
        )
    }
    fn is_ident(s: &str) -> bool {
        let mut cs = s.chars();
        match cs.next() {
            Some(c) if c.is_ascii_alphabetic() || c == '_' || c == '$' => {}
            _ => return false,
        }
        cs.all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '$')
    }
    // Local → exported: the legacy `__fn_<name>` rule strips the prefix
    // (non-identifier suffixes export bare); plain names export as-is.
    fn exported_name(local: &str) -> String {
        let stripped = local.strip_prefix("__fn_").unwrap_or(local);
        if is_ident(stripped) {
            stripped.to_string()
        } else {
            local.to_string()
        }
    }
    for st in body.drain(..) {
        let mut keep = false;
        let mut export: Option<String> = None;
        match st.get("type").and_then(|t| t.as_str()) {
            Some("VariableDeclaration") => {
                keep = true;
                // `const f = arrow` / `let f = function…` declarators.
                if let Some(ds) = st.get("declarations").and_then(|d| d.as_array())
                {
                    for d in ds {
                        let nm = d.get("id").and_then(ident_name);
                        let is_fn = d.get("init").map(is_fn_value).unwrap_or(false);
                        if let Some(n) = nm {
                            if is_fn {
                                export = Some(n.to_string());
                            }
                        }
                    }
                }
            }
            Some("FunctionDeclaration") => {
                keep = true;
                if let Some(n) = st.get("id").and_then(ident_name) {
                    export = Some(n.to_string());
                }
            }
            Some("ExpressionStatement") => {
                // `f = arrow` defines (binding from the prologue `let`)
                // plus the legacy `__fn_x = …` defines; driver
                // calls/prints/assignments drop.
                if let Some(e) = st.get("expression") {
                    let is_assign = e.get("type").and_then(|t| t.as_str())
                        == Some("AssignmentExpression");
                    if is_assign {
                        let left = e.get("left").and_then(ident_name);
                        let right_is_fn =
                            e.get("right").map(is_fn_value).unwrap_or(false);
                        if let Some(n) = left {
                            if right_is_fn || n.starts_with("__fn_") {
                                keep = true;
                                export = Some(n.to_string());
                            }
                        }
                    }
                }
            }
            _ => {}
        }
        if let Some(n) = export {
            let e = exported_name(&n);
            if !fns.iter().any(|(l, _)| l == &n) {
                fns.push((n, e));
            }
        }
        if keep {
            kept.push(st);
        }
    }
    let mut new_body = Vec::new();
    let ns = root.join("harness/sh2-namespace.mjs");
    new_body.push(serde_json::json!({
        "type": "ImportDeclaration",
        "specifiers": [{
            "type": "ImportSpecifier",
            "imported": {"type": "Identifier", "name": "sh2"},
            "local": {"type": "Identifier", "name": "sh2"}
        }],
        "source": {"type": "Literal", "value": ns.to_string_lossy(), "raw": null}
    }));
    new_body.extend(kept);
    if !fns.is_empty() {
        let specifiers: Vec<serde_json::Value> = fns
            .iter()
            .map(|(local, exported)| {
                serde_json::json!({
                    "type": "ExportSpecifier",
                    "local": {"type": "Identifier", "name": local},
                    "exported": {"type": "Identifier", "name": exported}
                })
            })
            .collect();
        new_body.push(serde_json::json!({
            "type": "ExportNamedDeclaration",
            "declaration": null,
            "specifiers": specifiers,
            "source": null
        }));
    }
    *body = new_body;
    serde_json::to_string(&v).map_err(|e| format!("--library: ESTree JSON serialize: {e}"))
}

/// ESTree JSON → JavaScript source, via `harness/estree-gen.mjs#generate`
/// (node subprocess; the same printer estree-runner.mjs uses before it
/// executes). The node-less fallback returns the JSON unchanged with a
/// stderr note — the JSON is still the consumable contract.
fn estree_json_to_js(root: &Path, estree_json: &str) -> Result<String, String> {
    #[cfg(not(target_family = "wasm"))]
    {
        use std::io::Write as _;
        let gen = root.join("harness/estree-gen.mjs");
        if !gen.exists() {
            return Err(format!("estree-gen printer not found at {}", gen.display()));
        }
        let script = "const { generate } = await import(process.env.SH2_ESTREE_GEN);\
            const chunks = [];\
            process.stdin.on('data', (c) => chunks.push(c));\
            process.stdin.on('end', () => {\
                try { process.stdout.write(generate(JSON.parse(Buffer.concat(chunks).toString('utf8')))); }\
                catch (e) { process.stderr.write(String(e)); process.exit(1); }\
            });";
        let mut child = std::process::Command::new("node")
            .arg("--input-type=module")
            .arg("-e")
            .arg(script)
            .env("SH2_ESTREE_GEN", &gen)
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .map_err(|e| format!("spawn node estree-gen: {e}"))?;
        child
            .stdin
            .take()
            .expect("stdin")
            .write_all(estree_json.as_bytes())
            .map_err(|e| format!("write estree json: {e}"))?;
        let out = child.wait_with_output().map_err(|e| format!("estree-gen: {e}"))?;
        if !out.status.success() {
            return Err(format!(
                "estree-gen failed: {}",
                String::from_utf8_lossy(&out.stderr).trim()
            ));
        }
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    }
    #[cfg(target_family = "wasm")]
    {
        let _ = root;
        Ok(estree_json.to_string())
    }
}

/// `--run`: execute the emitted ESTree via the reference runner.
fn run_estree(root: &Path, input: &str, estree: &[u8], stderr: &mut dyn std::io::Write) -> i32 {
    #[cfg(not(target_family = "wasm"))]
    {
        use std::io::Write;
        let runner = root.join("harness/estree-runner.mjs");
        let mut child = match std::process::Command::new("node")
            .arg(&runner)
            .arg("/dev/stdin")
            .arg("--source")
            .arg(input)
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::inherit())
            .stderr(std::process::Stdio::inherit())
            .spawn()
        {
            Ok(c) => c,
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler --run: spawn node: {e}");
                return 1;
            }
        };
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(estree);
        }
        match child.wait() {
            Ok(status) => status.code().unwrap_or(1),
            Err(e) => {
                let _ = writeln!(stderr, "otranspiler --run: {e}");
                1
            }
        }
    }
    #[cfg(target_family = "wasm")]
    {
        let _ = (root, input, estree);
        let _ = writeln!(
            stderr,
            "otranspiler --run: node spawn not available in this build"
        );
        1
    }
}

fn write_out(
    stdout: &mut dyn std::io::Write,
    stderr: &mut dyn std::io::Write,
    output: &str,
    data: &[u8],
) -> i32 {
    if output.is_empty() || output == "-" {
        if stdout.write_all(data).is_err() {
            return 1;
        }
        return 0;
    }
    if std::env::var_os("SH2_DEBUG_WRITE").is_some() {
        eprintln!("SH2_DEBUG_WRITE: about to write {} bytes to {}", data.len(), output);
    }
    match std::fs::write(output, data) {
        Ok(()) => 0,
        Err(e) => {
            let _ = writeln!(stderr, "otranspiler: {e}");
            1
        }
    }
}

/// Run the CLI as a process would: workspace root auto-located, output to
/// real stdout/stderr. This is the entire "binary" — see `src/main.rs`.
pub fn cli(args: &[String]) -> i32 {
    let root = match workspace_root() {
        Some(r) => r,
        None => {
            eprintln!("otranspiler: cannot locate the workspace root (set OTRANSPILER_ROOT)");
            return 1;
        }
    };
    cli_at(&root, args, &mut std::io::stdout(), &mut std::io::stderr())
}

/// Run the CLI with output captured (no stdio): returns `(exit, stdout,
/// stderr)`. Used by the WASM C-ABI export and the tests.
pub fn cli_captured(root: &Path, args: &[String]) -> (i32, String, String) {
    let mut out: Vec<u8> = Vec::new();
    let mut err: Vec<u8> = Vec::new();
    let code = cli_at(root, args, &mut out, &mut err);
    (
        code,
        String::from_utf8_lossy(&out).into_owned(),
        String::from_utf8_lossy(&err).into_owned(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn root() -> PathBuf {
        workspace_root().expect("workspace root (sh2perl + frontends present)")
    }

    fn embed(args: &[&str]) -> (i32, String, String) {
        cli_captured(&root(), &args.iter().map(|s| s.to_string()).collect::<Vec<_>>())
    }

    /// Raw (unoptimized) shell -> A1 JSON with explicit A2 type verdicts.
    /// Use this when a test needs the analysis to see the source expressions
    /// themselves: shell_to_shir runs the constant-folding transforms and
    /// analyze's ingress runs the typed fold, either of which can remove a
    /// live constant variable or fold an overflowing RHS to a literal.
    fn raw_a1(src: &str, types: &[(&str, debashl::ir::IrType)]) -> String {
        let cmds = debashl::Parser::new(src).parse().expect("parse test source");
        let mut prog = debashl::shir::ast_to_ir_raw(&cmds);
        for (name, ty) in types {
            prog.var_types.push((name.to_string(), ty.clone()));
        }
        debashl::shir_json::shir_to_shir_json(&prog)
    }

    #[test]
    fn shell_parse_error_renders_an_exit_2_program_for_rust() {
        // bash exits 2 on a syntax error; the empty program exits 0. estree and
        // perl already had a fallback, rust did not (fail-rs bash_rc=2/rust_rc=0).
        let dir = std::env::temp_dir().join(format!("sh2-pe-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("bad.sh");
        std::fs::write(&p, "echo hello;; echo world\n").unwrap();
        let (rc, out, _err) = cli_captured(
            &dir,
            &["--target".to_string(), "rs".to_string(), p.display().to_string()],
        );
        assert_eq!(rc, 0);
        assert!(out.contains("ExitCode::from(2)"), "no exit-2 verdict:\n{out}");
        assert!(!out.contains("__SH_RC.load"), "empty program rendered:\n{out}");
        // a parser message containing `${`/`{` must stay an ARGUMENT
        let p2 = dir.join("bad2.sh");
        std::fs::write(&p2, "echo \"${var:?unset\"\n").unwrap();
        let (rc2, out2, _e2) = cli_captured(
            &dir,
            &["--target".to_string(), "rs".to_string(), p2.display().to_string()],
        );
        assert_eq!(rc2, 0);
        assert!(
            out2.contains("eprintln!(\"{}\""),
            "message interpolated into the format string:\n{out2}"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn stray_token_prints_a_diagnostic_instead_of_a_todo() {
        let dir = std::env::temp_dir().join(format!("sh2-wr-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("paren.sh");
        std::fs::write(&p, "echo hello\n)\n").unwrap();
        let (rc, out, _err) = cli_captured(
            &dir,
            &["--target".to_string(), "rs".to_string(), p.display().to_string()],
        );
        assert_eq!(rc, 0);
        assert!(out.contains("eprintln!"), "Warn dropped as a TODO:\n{out}");
        assert!(!out.contains("TODO(unsupported): stmt Warn"), "still a TODO:\n{out}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn regex_engine_selects_the_helper_and_does_not_leak() {
        // `--regex-engine posix` changes the emitted helper (and therefore
        // the manifest's dependency), and the choice must not survive the
        // render: harnesses call this repeatedly on one thread.
        let src = "x=abc\nif [[ $x =~ ^a ]]; then echo yes; fi\n";
        let dir = std::env::temp_dir().join(format!("sh2-rx-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("temp dir");
        let path = dir.join("t.sh");
        std::fs::write(&path, src).expect("write");
        let p = path.to_string_lossy().to_string();

        let (_, dflt, _) = embed(&["--target", "rs", p.as_str()]);
        assert!(dflt.contains("regex::Regex"), "default engine:\n{dflt}");
        assert!(!dflt.contains("revera::"), "default engine:\n{dflt}");

        let (rc, posix, err) = embed(&["--target", "rs", "--regex-engine", "posix", p.as_str()]);
        assert_eq!(rc, 0, "stderr: {err}");
        assert!(posix.contains("revera::Regex"), "posix engine:\n{posix}");
        assert!(!posix.contains("regex::Regex"), "posix engine:\n{posix}");

        let (_, again, _) = embed(&["--target", "rs", p.as_str()]);
        assert!(again.contains("regex::Regex"), "engine leaked:\n{again}");

        let (bad, _, berr) = embed(&["--target", "rs", "--regex-engine", "nope", p.as_str()]);
        assert_eq!(bad, 1, "unknown engine must be refused");
        assert!(berr.contains("--regex-engine"), "stderr: {berr}");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn analyze_json_shape() {
        // shell source -> raw A1 -> facts: scopes, types, ranges, widths.
        // `5**1` keeps x as an Arith node that the typed ingress does not
        // fold to a literal and dead-store; a plain `x=5` is folded away
        // before the facts are built.
        let a1 = raw_a1(
            "x=$((5**1))\ny=$((x + 1))\necho $x $y\n",
            &[
                ("x", debashl::ir::IrType::Int),
                ("y", debashl::ir::IrType::Int),
            ],
        );
        let facts = analyze(&a1, false).expect("analyze");
        let v: serde_json::Value = serde_json::from_str(&facts).expect("json");
        assert_eq!(v["mode"], "bash");
        let scopes = v["scopes"].as_array().expect("scopes");
        assert_eq!(scopes.len(), 1);
        assert_eq!(scopes[0]["name"], "<top>");
        let vars = &scopes[0]["vars"];
        assert_eq!(vars["x"]["type"], "int");
        assert_eq!(vars["x"]["range"], serde_json::json!(["5", "5"]));
        assert_eq!(vars["x"]["width"], "i32");
        assert_eq!(vars["y"]["type"], "int");
        assert!(!vars["y"]["vetoed"].as_bool().unwrap(), "5+1 is safe");
    }

    #[test]
    fn analyze_declare_and_scope_sets() {
        // Hand-built A1: module `g = 0`, function f with `global g`
        // writing 1, function o with plain local y. Facts must carry
        // final declare decisions plus the scope sets (no consumer
        // reimplements the policy or scans source for globals).
        let a1 = r#"{"type":"Program","contract_version":1,"imports":[],"requires":[],"var_types":[{"name":"g","type":"Int"},{"name":"y","type":"Int"}],"stmt_lines":[],"var_lengths":[],"var_const":[],"var_lifetimes":[],"var_nospace":[],"var_bash_env":[],"subs":[],"stmts":[{"type":"Assign","targets":[{"var":"g","sigil":null,"indices":[]}],"expr":{"type":"Int","value":0}},{"type":"Function","name":"f","params":[],"body":[{"type":"Global","names":["g"]},{"type":"Assign","targets":[{"var":"g","sigil":null,"indices":[]}],"expr":{"type":"Int","value":1}}]},{"type":"Function","name":"o","params":[],"body":[{"type":"Assign","targets":[{"var":"y","sigil":null,"indices":[]}],"expr":{"type":"Int","value":2}}]}]}"#;
        let facts = analyze(a1, true).expect("analyze");
        let v: serde_json::Value = serde_json::from_str(&facts).expect("json");
        let scopes = v["scopes"].as_array().expect("scopes");
        let by_name = |n: &str| {
            scopes
                .iter()
                .find(|s| s["name"] == n)
                .unwrap_or_else(|| panic!("no scope {n}"))
        };
        let top = by_name("<top>");
        assert_eq!(
            top["vars"]["g"]["declare"],
            serde_json::json!({"kind": "int", "width": "i32"}),
            "narrow global write keeps the module declare"
        );
        let f = by_name("f");
        assert_eq!(
            f["globals"],
            serde_json::json!(["g"]),
            "frontend globals survive in facts"
        );
        assert!(
            f["vars"]["g"]["declare"].is_null(),
            "global-shadowed name never declares in its function"
        );
        let o = by_name("o");
        assert_eq!(
            o["vars"]["y"]["declare"],
            serde_json::json!({"kind": "int", "width": "i32"}),
            "plain local still declares"
        );
    }

    #[test]
    fn analyze_vetoes_overflow() {
        // bash wrap is exact, but python mode quarantines narrow claims
        // over inexactly-evaluable RHS (wrap artifacts). Use raw A1: the
        // shell pipeline folds `2**100` to its wrapped 0 literal, which
        // would leave nothing for quarantine to inspect.
        let a1 = raw_a1(
            "big=$((2**100))\necho $big\n",
            &[("big", debashl::ir::IrType::Int)],
        );
        let py = analyze(&a1, true).expect("analyze");
        let v: serde_json::Value = serde_json::from_str(&py).expect("json");
        assert!(v["scopes"][0]["vars"]["big"]["vetoed"].as_bool().unwrap());
        let sh = analyze(&a1, false).expect("analyze");
        let w: serde_json::Value = serde_json::from_str(&sh).expect("json");
        assert!(!w["scopes"][0]["vars"]["big"]["vetoed"].as_bool().unwrap());
    }

    #[test]
    fn embed_fragment_has_no_preamble() {
        let (code, out, err) = embed(&["--embed-perl", "echo hi; x=5; echo $x"]);
        assert_eq!(code, 0, "stderr: {err}");
        for banned in [
            "#!/usr/bin/env perl",
            "use strict",
            "use warnings",
            "use Carp",
            "use English",
            "exit $main_exit_code",
            "my $main_exit_code",
        ] {
            assert!(!out.contains(banned), "fragment must not contain {banned:?}: {out}");
        }
        assert!(out.contains("do {"), "fragment wrapped in a do-block: {out}");
    }

    #[test]
    fn embed_bindings_gate_on_stderr() {
        // host-scope read: bare `$x` reuse, required binding reported
        let (code, out, err) = embed(&["--embed-perl", "--scope-vars", "x", "echo $x"]);
        assert_eq!(code, 0, "stderr: {err}");
        assert!(err.contains("REQUIRED: x"), "stderr: {err}");
        assert!(!out.contains("my $x"), "host-scope read must not be declared: {out}");
        // without scope: local `my $x = '';`, nothing required
        let (_, out2, err2) = embed(&["--embed-perl", "echo $x"]);
        assert!(out2.contains("my $x = '';"), "local decl: {out2}");
        assert!(!err2.contains("REQUIRED"), "stderr: {err2}");
    }

    #[test]
    fn embed_refusal_on_stderr() {
        // `exit 3` would terminate the host — refused, fallback eligible
        let (code, out, err) = embed(&["--embed-perl", "exit 3"]);
        assert_eq!(code, 0, "refusal is a verdict, not an error; stderr: {err}");
        assert!(err.contains("REFUSE"), "stderr: {err}");
        assert!(out.contains("exit"), "fragment still emitted for inspection: {out}");
    }

    #[test]
    fn embed_deterministic_across_runs() {
        let args = &["--embed-perl", "--scope-vars", "x", "x=$((x+1)); echo $x"];
        let (_, a, _) = embed(args);
        let (_, b, _) = embed(args);
        assert_eq!(a, b, "embed output must be byte-stable");
    }

    #[test]
    fn embed_english_and_backtick_flags() {
        // --english keeps English.pm names ($INPUT_RECORD_SEPARATOR/$OS_ERROR
        // in the cat emulation); the default normalizes to $/ / $!
        let snip = "y=$(cat /etc/hostname); echo $y";
        let (_, out_en, _) = embed(&["--embed-perl", "--english", snip]);
        let (_, out_def, _) = embed(&["--embed-perl", snip]);
        assert!(
            out_en.contains("$INPUT_RECORD_SEPARATOR") && out_en.contains("$OS_ERROR"),
            "--english keeps English.pm names: {out_en}"
        );
        assert!(
            out_def.contains("local $/") && out_def.contains("$!"),
            "default normalizes: {out_def}"
        );
        // --backtick preserves trailing newlines (drops the chomp the
        // standalone $() semantics apply); default strips them. Use the cat
        // capability capture: `$(echo hi)` is now constant-folded before
        // capture lowering, so it no longer carries a capture-strip marker.
        let snip2 = "x=$(cat /etc/hostname); echo $x";
        let (_, out_bt, _) = embed(&["--embed-perl", "--backtick", snip2]);
        let (_, out_nb, _) = embed(&["--embed-perl", snip2]);
        let strip = "$__sh_cap =~ s/\\n+\\z//";
        assert!(
            !out_bt.contains(strip) && out_nb.contains(strip),
            "--backtick must drop the command-substitution chomp: {out_bt} / {out_nb}"
        );
    }

    // `--library` reshape (pure ESTree-JSON transform — no CLI needed).
    fn lib_arrow() -> serde_json::Value {
        serde_json::json!({"type":"ArrowFunctionExpression","params":[],"body":{"type":"BlockStatement","body":[]}})
    }
    fn lib_id(name: &str) -> serde_json::Value {
        serde_json::json!({"type":"Identifier","name":name})
    }
    fn lib_call(name: &str) -> serde_json::Value {
        serde_json::json!({"type":"ExpressionStatement","expression":{"type":"CallExpression","callee":lib_id(name),"arguments":[],"optional":false}})
    }
    fn lib_reshape(body: Vec<serde_json::Value>) -> String {
        let prog = serde_json::json!({"type":"Program","body":body});
        apply_library(&root(), &prog.to_string()).expect("library reshape")
    }
    fn lib_decl(kind: &str, name: &str, init: serde_json::Value) -> serde_json::Value {
        serde_json::json!({"type":"VariableDeclaration","kind":kind,"declarations":[{"type":"VariableDeclarator","id":lib_id(name),"init":init}]})
    }

    #[test]
    fn library_exports_bare_assignment_define() {
        // current param-lift shape: prologue `let` + `f = arrow`.
        let out = lib_reshape(vec![
            lib_decl(
                "let",
                "f",
                serde_json::json!({"type":"Literal","value":null}),
            ),
            serde_json::json!({"type":"ExpressionStatement","expression":{"type":"AssignmentExpression","operator":"=","left":lib_id("f"),"right":lib_arrow()}}),
            lib_call("f"),
        ]);
        assert!(out.contains("ImportDeclaration"), "import kept: {out}");
        assert!(
            out.contains("\"local\":{\"name\":\"f\",\"type\":\"Identifier\"}")
                && out.contains("\"exported\":{\"name\":\"f\",\"type\":\"Identifier\"}"),
            "f exported: {out}"
        );
        assert!(!out.contains("CallExpression"), "driver dropped: {out}");
    }

    #[test]
    fn library_exports_const_arrow_and_function_decl() {
        let out = lib_reshape(vec![
            lib_decl("const", "g", lib_arrow()),
            serde_json::json!({"type":"FunctionDeclaration","id":lib_id("h"),"params":[],"body":{"type":"BlockStatement","body":[]},"generator":false,"expression":false,"async":false}),
            lib_call("g"),
        ]);
        assert!(
            out.contains("\"local\":{\"name\":\"g\",\"type\":\"Identifier\"}")
                && out.contains("\"local\":{\"name\":\"h\",\"type\":\"Identifier\"}"),
            "both exported: {out}"
        );
        assert!(!out.contains("CallExpression"), "driver dropped: {out}");
    }

    #[test]
    fn library_keeps_legacy_fn_prefix_and_drops_plain_rebinds() {
        // legacy `__fn_f = …` still exports stripped; a plain VALUE
        // rebind (`f = 5`) is driver, not a define — dropped.
        let out = lib_reshape(vec![
            serde_json::json!({"type":"ExpressionStatement","expression":{"type":"AssignmentExpression","operator":"=","left":lib_id("__fn_f"),"right":lib_arrow()}}),
            serde_json::json!({"type":"ExpressionStatement","expression":{"type":"AssignmentExpression","operator":"=","left":lib_id("f"),"right":{"type":"Literal","value":5}}}),
        ]);
        assert!(
            out.contains("\"local\":{\"name\":\"__fn_f\",\"type\":\"Identifier\"}")
                && out.contains("\"exported\":{\"name\":\"f\",\"type\":\"Identifier\"}"),
            "legacy stripped: {out}"
        );
        assert!(!out.contains("\"value\":5"), "value rebind dropped: {out}");
    }

    #[test]
    fn library_driver_only_has_no_export() {
        let out = lib_reshape(vec![lib_call("f")]);
        assert!(!out.contains("ExportSpecifier"), "no export: {out}");
        assert!(!out.contains("CallExpression"), "driver dropped: {out}");
    }

    // ── Negative / unsupported-input contract ─────────────────────────
    // A syntax error or unsupported input must fail cleanly (non-zero exit,
    // clear stderr, empty stdout) instead of emitting a silently wrong empty
    // program. Targets whose gate requires bash-parity keep their exit-2
    // fallback program, and that fallback must also work through aliases.

    #[test]
    fn unsupported_shell_syntax_fails_cleanly_for_targets_without_fallback() {
        let dir = std::env::temp_dir().join(format!("sh2-neg-parse-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("bad.sh");
        std::fs::write(&p, "echo hello;; echo world\n").unwrap();
        let p = p.to_string_lossy().to_string();
        for target in ["sh", "c", "go", "java", "zig", "fish", "zsh", "glsl", "glslv"] {
            let (rc, out, err) = embed(&["--target", target, p.as_str()]);
            assert_ne!(rc, 0, "{target}: syntax error must fail, stderr: {err}");
            assert!(out.is_empty(), "{target}: emitted code on syntax error: {out}");
            assert!(
                err.contains("parse error"),
                "{target}: diagnostics must name the parse error: {err}"
            );
        }
        // `--library` cannot be built from an unparseable source: a library
        // with the exit-2 driver stripped would silently export nothing.
        let (rc, out, err) = embed(&["--target", "js", "--library", p.as_str()]);
        assert_ne!(rc, 0, "library from syntax error must fail: {err}");
        assert!(out.is_empty(), "library emitted on syntax error: {out}");
        assert!(err.contains("unparseable shell source"), "stderr: {err}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn shell_parse_error_fallback_covers_target_aliases() {
        let dir = std::env::temp_dir().join(format!("sh2-neg-alias-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("bad.sh");
        std::fs::write(&p, "echo hello;; echo world\n").unwrap();
        let p = p.to_string_lossy().to_string();
        let (rc, out, err) = embed(&["--target", "python", p.as_str()]);
        assert_eq!(rc, 0, "python alias fallback stderr: {err}");
        assert!(out.contains("sys.exit(2)"), "python alias emitted wrong code:\n{out}");
        let (rc, out, err) = embed(&["--target", "rust", p.as_str()]);
        assert_eq!(rc, 0, "rust alias fallback stderr: {err}");
        assert!(out.contains("ExitCode::from(2)"), "rust alias emitted wrong code:\n{out}");
        let (rc, out, err) = embed(&["--target", "perl", p.as_str()]);
        assert_eq!(rc, 0, "perl alias fallback stderr: {err}");
        assert!(out.to_lowercase().contains("exit 2"), "perl alias emitted wrong code:\n{out}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn malformed_a1_missing_input_and_unknown_languages_fail_cleanly() {
        let dir = std::env::temp_dir().join(format!("sh2-neg-a1-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let bad = dir.join("bad.shir");
        std::fs::write(&bad, "not json\n").unwrap();
        let bad_s = bad.to_string_lossy().to_string();
        let empty = dir.join("empty.shir");
        std::fs::write(&empty, "{}\n").unwrap();
        let empty_s = empty.to_string_lossy().to_string();
        let missing = dir.join("does-not-exist.sh");
        let missing_s = missing.to_string_lossy().to_string();
        let ok = dir.join("ok.sh");
        std::fs::write(&ok, "echo ok\n").unwrap();
        let ok_s = ok.to_string_lossy().to_string();
        let cases: Vec<(Vec<&str>, &str)> = vec![
            (vec!["--target", "rs", bad_s.as_str()], "invalid JSON"),
            (vec!["--target", "rs", empty_s.as_str()], "missing field"),
            (vec!["--target", "c", bad_s.as_str()], "invalid JSON"),
            (vec!["--target", "nope", ok_s.as_str()], "not wired"),
            (vec!["--target", "rs", missing_s.as_str()], "read"),
            (vec!["--source-lang", "nope", ok_s.as_str()], "source language"),
        ];
        for (args, needle) in cases {
            let (rc, out, err) = embed(&args);
            assert_ne!(rc, 0, "{args:?}: must fail, stderr: {err}");
            assert!(out.is_empty(), "{args:?}: emitted output on failure: {out}");
            assert!(
                err.contains(needle),
                "{args:?}: stderr must contain {needle:?}: {err}"
            );
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn invalid_and_conflicting_options_fail_cleanly() {
        let dir = std::env::temp_dir().join(format!("sh2-neg-opt-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let ok = dir.join("ok.sh");
        std::fs::write(&ok, "echo ok\n").unwrap();
        let ok_s = ok.to_string_lossy().to_string();
        let cargo = dir.join("cargo");
        let cargo_s = cargo.to_string_lossy().to_string();
        let cases: Vec<(Vec<&str>, &str)> = vec![
            (vec!["--target", "js", "--library", "--run", ok_s.as_str()], "--library and --run"),
            (vec!["--target", "estree", "--library", ok_s.as_str()], "--library"),
            (vec!["--target", "js", "--runtime", "nope", ok_s.as_str()], "--runtime"),
            (vec!["--target", "js", "--runtime", "module", ok_s.as_str()], "--runtime module"),
            (vec!["--target", "js", "--cargo-dir", cargo_s.as_str(), ok_s.as_str()], "--cargo-dir"),
            (vec!["--target", "rs", "--run", ok_s.as_str()], "--run"),
            (vec!["--target", "rs", "--regex-engine", "nope", ok_s.as_str()], "--regex-engine"),
            (vec!["--target", "rs", "--runtime", "nope", ok_s.as_str()], "--runtime"),
        ];
        for (args, needle) in cases {
            let (rc, out, err) = embed(&args);
            assert_ne!(rc, 0, "{args:?}: must fail, stderr: {err}");
            assert!(out.is_empty(), "{args:?}: emitted output on failure: {out}");
            assert!(
                err.contains(needle),
                "{args:?}: stderr must contain {needle:?}: {err}"
            );
        }
        assert!(!cargo.exists(), "--cargo-dir was created for a rejected target");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
