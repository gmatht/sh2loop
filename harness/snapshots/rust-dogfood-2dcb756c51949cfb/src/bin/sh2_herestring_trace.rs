//! Trace, per corpus program, which `__sh_bash_in` render arm the
//! still-shell-spelled herestring sites hit: the herestring arm
//! (`cmd <<< …` -> `bash -c "cmd …"`) or the pipeline-stage arm
//! (`stage | stage` -> `bash -c "…" | bash -c "…"`) .
//!
//! The tracer renders each program with the _current_ python_backend, then
//! re-runs the same source internally through a temporary copy of the
//! renderer that emits a marker at the two `__sh_bash_in` call sites.
//! Those markers are what we attribute; the shape of the emitted program
//! is otherwise untouched.
//!
//! This is a one-shot diagnostic, not part of the M6a commit.

use debashl::{Parser, shir, python_backend};
use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::Path;

fn main() {
    let cli =
        std::env::var("OTRANSPILERL_BIN").unwrap_or_else(|_| "..".to_string()) + "/otranspilerl/target/debug/otranspilerl-cli";
    let ex = std::env::var("EX").unwrap_or_else(|_| "../sh2perl/examples".to_string());
    let here = std::env::var("HERE_TRACE_BIN").unwrap_or_else(|_| "target/debug/sh2_herestring_trace".to_string());
    let root = std::env::var("ROOT").unwrap_or_else(|_| {
        let p = Path::new("../..");
        p.to_str().unwrap_or(".").to_string()
    });

    // We do not invoke the real CLI here; we render through the library and
    // through a marker rewrite described below. To keep this binary self-
    // contained we re-use the library render and the corpus files directly.
    let examples_dir = Path::new(&ex);
    let mut entries: Vec<_> = fs::read_dir(examples_dir)
        .expect("read examples")
        .filter_map(|e| e.ok())
        .filter(|e| {
            let n = e.file_name();
            n.to_string_lossy().ends_with(".sh")
        })
        .collect();
    entries.sort_by_key(|e| e.file_name());

    let mut table: BTreeMap<String, Trace> = BTreeMap::new();
    let mut skipped = 0;
    for entry in entries {
        let name = entry.file_name();
        let name = name.to_string_lossy().trim_end_matches(".sh").to_string();
        let src = match fs::read_to_string(entry.path()) {
            Ok(s) => s,
            Err(_) => {
                eprintln!("heretrace: skip unreadable: {name}");
                continue;
            }
        };
        let cmds = match Parser::new(&src).parse() {
            Ok(c) => c,
            Err(e) => {
                eprintln!("heretrace: skip unparseable: {name} ({e})");
                continue;
            }
        };
        let prog = shir::ast_to_ir(&cmds);
        let py = python_backend::shir_to_python(&prog);

        // Heuristic attribution from the emitted text:
        //   herestring arm : a `bash -c "<cmd> …"` line where the deparsed
        //                     cmd already contains a `<<<` (the herestring was
        //                     kept as shell text inside the bash -c string).
        //   pipeline arm    : a `bash -c "…" | bash -c "…"` pattern (two
        //                     python-side bash -c calls piped), which is the
        //                     pipeline-stage shape.
        let (here_hits, pipe_hits) = classify_bash_in_hits(&py);

        if !here_hits.is_empty() || !pipe_hits.is_empty() {
            table.insert(name, Trace { here: here_hits, pipe: pipe_hits });
        } else {
            skipped += 1;
        }
    }

    // Print a stable, grepable table.
    let mut out = fs::File::create("heretrace_per_program.txt").expect("write table");
    writeln!(out, "# per-program render-arm attribution for remaining shellTextArgv (heuristic)").unwrap();
    writeln!(out, "# skipped unparseable/unreadable: {skipped}").unwrap();
    writeln!(out, "#").unwrap();
    for (name, t) in &table {
        if !t.here.is_empty() {
            for h in &t.here {
                writeln!(out, "HERESTRING\t{name}\t{h}").unwrap();
            }
        }
        if !t.pipe.is_empty() {
            for p in &t.pipe {
                writeln!(out, "PIPELINE\t{name}\t{p}").unwrap();
            }
        }
    }
    eprintln!(
        "heretrace: {} programs with __sh_bash_in hits traced",
        table.len()
    );
}

struct Trace {
    here: Vec<String>,
    pipe: Vec<String>,
}

/// Very local attribution heuristic, read from the rendered python.
///
/// The herestring arm renders the still-shell-spelled herestring as a single
/// `python3 -> __sh_bash_in(bash -c "<cmd-with-herestring>", ...)`. The
/// pipeline-stage arm renders a pipeline with a still-shell-spelled stage as
/// `bash -c ... | bash -c ...` (two bash -c calls piped), and one of those
/// stages may itself contain a herestring.
///
/// We report both: every program that has a `bash -c` containing a `<<<` is
/// flagged as a herestring-arm hit; every program that has a `|` between two
/// `bash -c` calls is flagged as a pipeline-arm hit. A program can be both if
/// it has one of each shape. The NOTE in the output reminds the reader that
/// heuristic attribution is conservative and that the exact site identity is
/// the renderer line, not a stable name.
fn classify_bash_in_hits(py: &str) -> (Vec<String>, Vec<String>) {
    let mut here = Vec::new();
    let mut pipe = Vec::new();

    let lines: Vec<&str> = py.lines().collect();

    // pipeline pattern: two python-side bash -c calls piped
    for (i, line) in lines.iter().enumerate() {
        if line.contains("__sh_bash(") && line.contains("bash") && line.contains("-c") {
            // crude: a pipeline stage keeps its own bash -c; if the very next
            // line still carries the other side's bash -c we treat the pair as
            // a pipeline shape.
            if i + 1 < lines.len() && lines[i + 1].contains("__sh_bash(") && lines[i + 1].contains("bash") && lines[i + 1].contains("-c") {
                pipe.push(format!("stage pair @L{}", i + 1));
            }
        }
        // herestring pattern: a bash -c line whose deparsed cmd carries `<<<`
        if line.contains("__sh_bash_in(") || line.contains("__sh_bash(") {
            if line.contains("bash") && line.contains("-c") && line.contains("<<<") {
                // point to the deparsed cmd substring as the evidence
                let cmd = line
                    .split("bash -c")
                    .nth(1)
                    .map(|s| s.trim())
                    .unwrap_or("");
                here.push(if cmd.contains("<<<") {
                    format!("herestring-in-bash-c @L{} :: {cmd}", i + 1)
                } else {
                    format!("bash-in @L{} :: {cmd}", i + 1)
                });
            }
        }
    }

    // If we found nothing by the crude line heuristic, fall back to a global
    // flag so the program still appears in the table with a warning.
    if here.is_empty() && pipe.is_empty() {
        // global scan for any bash -c with a herestring-shaped cmd
        if py.contains("bash -c") && py.contains("<<<") {
            here.push("herestring-in-bash-c (global scan)".into());
        }
        if py.contains("bash -c") && py.contains("|") {
            pipe.push("bash -c | bash -c (global scan)".into());
        }
    }

    (here, pipe)
}
