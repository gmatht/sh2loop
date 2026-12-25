//! Diagnostic: attribute every remaining `__sh_bash_in(...)` call site across
//! the corpus to the renderer arm that emits it, using the same library render
//! path the census uses (debashl::python_backend::shir_to_python).
//!
//! We DO NOT re-implement the renderer here. We render each program through the
//! real library, then read the emitted text for `__sh_bash_in(` call sites and
//! classify them. Attribution is read from the text, with a few textual guards.

use debashl::{Parser, shir, python_backend};
use std::fs;
use std::path::Path;

// bash builtins that the python renderer treats as builtins (not exec'd as a
// program). This is a diagnostic recapture of the rule the renderer uses; it
// is NOT the source of truth for acceptance (the code is). It is close enough
// to name the class.
fn is_known_builtin(head: &str) -> bool {
    matches!(
        head.to_lowercase().as_str(),
        "readarray"
            | "mapfile"
            | "read"
            | "echo"
            | "printf"
            | "pwd"
            | "true"
            | "false"
            | "cd"
            | "wait"
            | "unset"
            | "typeset"
            | "declare"
            | "local"
            | "export"
            | "command"
            | "getopts"
            | "let"
            | "logout"
            | "bind"
            | "history"
            | "help"
            | "shopt"
            | "trap"
            | "bg"
            | "fg"
            | "dirs"
            | "disown"
            | "jobs"
            | "kill"
            | "set"
            | "suspend"
            | "umask"
    )
}

/// Extract every substring that starts with `needle(` and ends at the matching
/// right paren, using a balanced-paren scan. Returns the full matched text
/// including the leading `needle(`.
fn balanced_call_sites(text: &str, needle: &str) -> Vec<String> {
    let mut out = Vec::new();
    let n = text.len();
    let nl = needle.len();
    let mut i = 0;
    while i + nl <= n {
        if text[i..].starts_with(needle) && i + nl < n && text.as_bytes()[i + nl] == b'(' {
            let mut depth = 1usize;
            let mut j = i + nl + 1;
            while j < n && depth > 0 {
                match text.as_bytes()[j] {
                    b'(' => depth += 1,
                    b')' => depth -= 1,
                    b'\\' if j + 1 < n => j += 1,
                    _ => {}
                }
                j += 1;
            }
            if depth == 0 {
                out.push(text[i..j].to_string());
            }
            i = j;
        } else {
            i += 1;
        }
    }
    out
}

struct Attribution {
    program: String,
    head: String,
    builtin: String,
    stdin_class: String,
    arm: String,
    accept: String,
    reason: String,
    call_text: String,
}

fn classify(program: &str, site: &str) -> Attribution {
    let trimmed = site.trim();
    let argv_text = argv_text(trimmed);
    let data_text = last_arg(trimmed);

    let head = head_word(&argv_text);
    let builtin: String = if is_known_builtin(&head) { "yes".to_string() } else { "no".to_string() };

    // stdin class, from the data arg text
    let stdin_class: String = stdin_class_from(&data_text).to_string();

    let (arm, accept, reason) =
        arm_and_accept(&head, &argv_text, &data_text, &stdin_class, &builtin);

    Attribution {
        program: program.to_string(),
        head: head.to_string(),
        builtin: builtin.to_string(),
        stdin_class: stdin_class.to_string(),
        arm: arm.to_string(),
        accept: accept.to_string(),
        reason: reason.to_string(),
        call_text: trimmed.to_string(),
    }
}

fn argv_text(site: &str) -> String {
    // `sh_bash_in(<text>, ...)`. Grab the text between the first `(` and the
    // first `,` at depth 1.
    let inner = match site.find('(') {
        Some(p) => &site[p + 1..],
        None => return String::new(),
    };
    let mut d = 0;
    let mut comma = None;
    for (i, c) in inner.char_indices() {
        if c == '(' {
            d += 1;
        } else if c == ')' {
            break;
        } else if c == ',' && d == 0 {
            comma = Some(i);
            break;
        }
    }
    match comma {
        Some(i) => inner[..i].trim().to_string(),
        None => inner.trim().to_string(),
    }
}

fn last_arg(site: &str) -> String {
    // from the LAST top-level `,` to the final `)`.
    let inner = match site.find('(') {
        Some(p) => &site[p + 1..],
        None => return String::new(),
    };
    let mut d = 0;
    let mut last_comma = None;
    for (i, c) in inner.char_indices() {
        if c == '(' {
            d += 1;
        } else if c == ')' {
            break;
        } else if c == ',' && d == 0 {
            last_comma = Some(i);
        }
    }
    match last_comma {
        Some(i) => inner[i + 1..].trim().to_string(),
        None => inner.trim().to_string(),
    }
}

fn head_word(argv_text: &str) -> String {
    // The deparsed text is `bash -c "<cmd...>"`, so the head is the first word
    // inside the first quoted chunk after `bash -c`.
    let after = match argv_text.find("bash -c") {
        Some(p) => &argv_text[p + 7..],
        None => return String::new(),
    };
    let first = after.trim();
    let q = if first.starts_with('\'') {
        '\''
    } else if first.starts_with('"') {
        '"'
    } else {
        return String::new();
    };
    let mut end = None;
    for (i, c) in first[1..].char_indices() {
        if c == q {
            end = Some(i + 1);
            break;
        }
    }
    match end {
        Some(i) => first[1..i].trim().to_string(),
        None => String::new(),
    }
}

fn stdin_class_from(data_text: &str) -> &str {
    if data_text.contains("fork_capture") || data_text.contains("__sh_fork_capture") {
        return "fork_capture";
    }
    if data_text.contains("+ chr(10)") || data_text.contains("chr(10)") {
        return "literal_herestring";
    }
    if data_text.contains("subprocess.run") || data_text.contains("bash -c") {
        return "pipeline_stdin_candidate";
    }
    if data_text.is_empty() {
        return "none";
    }
    "unknown"
}

fn arm_and_accept<'a>(
    _head: &'a str,
    argv_text: &'a str,
    data_text: &'a str,
    stdin_class: &'a str,
    builtin: &'a str,
) -> (&'a str, &'a str, &'a str) {
    // builtin head: run_spec refuses builtin heads (except documented execable
    // carve-outs). readarray is a builtin -> refuse.
    if builtin == "yes" {
        return (
            "builtin_head_fork_capture",
            "would_refuse",
            "builtin head refused by run_spec (readarray is a bash builtin, not an exec program)",
        );
    }

    // external command: check for `<<<` inside the deparsed cmd
    let herestring_sign = argv_text.contains("<<<")
        || data_text.contains("<<<")
        || argv_text.contains("herestring");

    if herestring_sign {
        if stdin_class == "fork_capture" {
            return (
                "herestring",
                "would_refuse",
                "herestring arm emits __sh_bash_in because run_spec refuses: payload is not a literal argv data we can feed to __sh_here",
            );
        }
        return (
            "herestring",
            "would_refuse",
            "herestring arm still emits __sh_bash_in; run_spec refused (non-literal argv word or builtin head or other refusal)",
        );
    }

    if argv_text.contains("bash -c") {
        return (
            "pipeline_stage_candidate",
            "would_refuse",
            "pipeline-stage arm candidate: single call-site text is not enough to confirm it is one stage of a `|` pipeline; needs pipeline context",
        );
    }

    ("unknown", "would_refuse", "cannot classify from call-site text alone")
}

fn main() {
    let corpus_dirs: Vec<&str> = vec!["../sh2perl/examples"];

    let mut rows: Vec<Attribution> = Vec::new();
    let mut rendered_total: usize = 0;
    let mut render_failed: usize = 0;
    let mut no_bash_in: usize = 0;

    for dir in &corpus_dirs {
        let path = Path::new(dir);
        if !path.exists() {
            eprintln!("dir missing: {dir}");
            continue;
        }
        let mut entries: Vec<_> = match fs::read_dir(path) {
            Ok(r) => r.filter_map(|e| e.ok()).collect(),
            Err(e) => {
                eprintln!("read_dir failed for {dir}: {e}");
                continue;
            }
        };
        entries.sort_by_key(|e| e.file_name());

        for entry in entries {
            let name = match entry.file_type() {
                Ok(t) if t.is_file() => entry.file_name().to_string_lossy().into_owned(),
                _ => continue,
            };
            if !name.ends_with(".sh") {
                continue;
            }
            let full = path.join(&name);
            let src = match fs::read_to_string(&full) {
                Ok(s) => s,
                Err(_) => {
                    render_failed += 1;
                    continue;
                }
            };

            let cmds = match Parser::new(&src).parse() {
                Ok(c) => c,
                Err(_) => {
                    render_failed += 1;
                    continue;
                }
            };
            let prog = shir::ast_to_ir(&cmds);
            let py = python_backend::shir_to_python(&prog);
            rendered_total += 1;

            let sites = balanced_call_sites(&py, "sh_bash_in");
            // drop the helper definition site
            let sites: Vec<_> = sites
                .into_iter()
                .filter(|s| !s.starts_with("sh_bash_in(text, pos, env, data)"))
                .collect();
            if sites.is_empty() {
                no_bash_in += 1;
                continue;
            }

            for site in &sites {
                rows.push(classify(&name, site));
            }
        }
    }

    // report
    eprintln!(
        "rendered {rendered_total} programs; {render_failed} skipped/failed; {no_bash_in} with no __sh_bash_in; remaining sites: {}",
        rows.len()
    );

    // print a header so the table is grepable
    println!("ATTRS\tprogram\thead\tbuiltin\tstdin_class\tarm\taccept_run_spec\treason\tcall_text");
    for r in &rows {
        println!("ATTR\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
            r.program,
            r.head,
            r.builtin,
            r.stdin_class,
            r.arm,
            r.accept,
            r.reason,
            r.call_text.trim());
    }
}
