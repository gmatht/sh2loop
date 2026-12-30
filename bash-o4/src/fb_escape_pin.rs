//! Pin for the `printf '%b'` escape grammar that `fb_frame_b` re-implements.
//!
//! `fb_frame_b` decodes escapes in the device (`fb_frame_decode` in
//! `sh2perl/runtime/fbdev.c`), so the grammar it implements belongs to bash,
//! not to us. A pixel golden cannot see the difference between the bytes bash
//! would have written and the bytes the device thought bash would have
//! written: both are a frame. This pin walks one table
//! (`tools/fb0_conformance/cases/escapes/matrix.txt`, one row per grammar
//! feature, grouped by `# --- construct ---` headings) down both paths and
//! compares hex byte-for-byte:
//!
//!   * the device's decoder, through `sh2perl/runtime/tools/fbdev-frame-diff.c`
//!     (the same `fb_frame_decode` the lift calls), and
//!   * bash's own `printf '%b'`, live when a usable bash is on `PATH`.
//!
//! With no usable bash the reference is the checked-in
//! `cases/escapes/bash-hex.golden`, captured from real bash. That is a real
//! comparison, not a skip: a missing or short fixture fails. When bash *is*
//! present the fixture must also equal live bash, so it cannot rot into
//! "whatever the decoder does now".
//!
//! Deliberate differences are not baked into the fixture: the one known
//! out-of-grammar construct (`\u`/`\U`, locale-dependent in bash and not
//! claimed by `fb_frame_b`) is kept out of the matrix, and the matrix header
//! says so. Everything that is in the matrix must agree with bash.
//!
//! Refresh the fixture after changing the matrix (needs bash and xxd):
//!
//! ```sh
//! cd bash-o4
//! awk 'length($0) && $0 !~ /^#/' tools/fb0_conformance/cases/escapes/matrix.txt |
//! while IFS= read -r line || [ -n "$line" ]; do
//!     printf '%b' "$line" | xxd -p -c 100000 | tr -d '\n'
//!     printf '\n'
//! done > tools/fb0_conformance/cases/escapes/bash-hex.golden
//! ```

use std::path::PathBuf;
use std::process::Command;

/// Deliberate, out-of-grammar constructs: **not** matrix rows, and the test
/// asserts they stay out. This is the exemption list the contract requires,
/// with its rationale in code rather than only in prose.
///
/// `bash`'s `%b` expands `\uHHHH`/`\UHHHHHHHH` per locale (under UTF-8
/// `\u00e9` is `c3 a9`; under `LC_ALL=C` it is the literal six bytes), and
/// `fb_frame_b`'s documented grammar does not claim them at all. Encoding
/// that as an expected difference would make the device's answer depend on
/// the locale of whoever generated the table; keeping the constructs out of
/// the table, and failing if one is added without updating this list, is the
/// only form that cannot silently drift.
///
/// Everything else the matrix names — `\0NNN`, `\xHH`, `\c`, `\\`, unknown
/// escapes, a trailing backslash, embedded NULs — must match bash exactly.
/// Non-`%s`/`%b` format strings are not `fb_frame_b` inputs at all: the lift
/// refuses them (`tools/fb0_conformance/cases/refuse/r4-printf-d` etc.), which
/// the fb0 corpus pins.
const EXEMPT_CONSTRUCTS: &[(&str, &str)] = &[
    (
        "\\u",
        "bash %b expands \\uHHHH per locale (UTF-8 and LC_ALL=C differ); fb_frame_b does not claim it",
    ),
    (
        "\\U",
        "bash %b expands \\UHHHHHHHH per locale (UTF-8 and LC_ALL=C differ); fb_frame_b does not claim it",
    ),
];

/// One row of the matrix: the raw `printf '%b'` argument and the construct
/// heading it sits under (used only to make a failure readable).
struct Case {
    group: String,
    text: String,
}

fn bash_o4_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
}

fn runtime_dir() -> PathBuf {
    bash_o4_dir().join("../sh2perl/runtime")
}

fn matrix_path() -> PathBuf {
    bash_o4_dir().join("tools/fb0_conformance/cases/escapes/matrix.txt")
}

fn golden_path() -> PathBuf {
    bash_o4_dir().join("tools/fb0_conformance/cases/escapes/bash-hex.golden")
}

fn read_cases() -> Vec<Case> {
    let path = matrix_path();
    let src = std::fs::read_to_string(&path)
        .unwrap_or_else(|e| panic!("escape pin: cannot read {}: {e}", path.display()));
    let mut cases = Vec::new();
    let mut group = String::from("ungrouped");
    for line in src.lines() {
        if let Some(heading) = line.strip_prefix("# --- ") {
            group = heading.trim_end_matches([' ', '-']).to_string();
            continue;
        }
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        cases.push(Case {
            group: group.clone(),
            text: line.to_string(),
        });
    }
    cases
}

fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write as _;
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        let _ = write!(s, "{b:02x}");
    }
    s
}

/// The device's decoding of every case, through the C driver that calls
/// `fb_frame_decode` — the grammar kernel `fb_frame_b` runs before a write.
fn device_hex(cases: &[Case]) -> Vec<String> {
    let rt = runtime_dir();
    let driver = rt.join("tools/fbdev-frame-diff.c");
    assert!(
        driver.is_file(),
        "escape pin: missing decoder driver {}; this test drives the device's \
         own fb_frame_decode through it",
        driver.display()
    );
    let dir = std::env::temp_dir().join(format!("bash-o4-escape-pin-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("escape pin: cannot make a temp dir");
    let cases_file = dir.join("cases.txt");
    let mut body = String::new();
    for c in cases {
        body.push_str(&c.text);
        body.push('\n');
    }
    std::fs::write(&cases_file, body).expect("escape pin: cannot write the case list");

    let exe = dir.join("frame-diff");
    let build = Command::new("cc")
        .arg("-O1")
        .arg("-I")
        .arg(&rt)
        .arg(&driver)
        .arg(rt.join("fbdev.c"))
        .arg(rt.join("fbwin.c"))
        .arg(rt.join("fb_gpu.c"))
        .arg("-lm")
        .arg("-ldl")
        .arg("-o")
        .arg(&exe)
        .output()
        .unwrap_or_else(|e| panic!("escape pin: cannot run cc: {e}"));
    if !build.status.success() {
        let _ = std::fs::remove_dir_all(&dir);
        panic!(
            "escape pin: cc could not build the decoder driver:\n{}",
            String::from_utf8_lossy(&build.stderr)
        );
    }

    let run = Command::new(&exe)
        .arg(&cases_file)
        .output()
        .unwrap_or_else(|e| panic!("escape pin: cannot run the decoder driver: {e}"));
    let _ = std::fs::remove_dir_all(&dir);
    assert!(
        run.status.success(),
        "escape pin: the decoder driver exited {}: {}",
        run.status,
        String::from_utf8_lossy(&run.stderr)
    );
    let text = String::from_utf8(run.stdout).expect("escape pin: decoder output is not UTF-8");
    let mut lines: Vec<String> = text.split('\n').map(str::to_string).collect();
    // One line per case, each terminated; drop the empty tail the final
    // newline leaves behind (an empty case output is an *empty line*, which
    // is still a line, so only the artifact goes).
    if lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    lines
}

/// True only for a bash that actually runs `printf`: a shim or a broken
/// interpreter on PATH must not turn the oracle into a silent agreement.
fn usable_bash() -> bool {
    Command::new("bash")
        .arg("-c")
        .arg("printf %s ok")
        .output()
        .map(|o| o.status.success() && o.stdout == b"ok")
        .unwrap_or(false)
}

/// Real bash's `printf '%b'` bytes for every case, hex-encoded.
fn bash_hex(cases: &[Case]) -> Option<Vec<String>> {
    if !usable_bash() {
        return None;
    }
    let mut out = Vec::with_capacity(cases.len());
    for c in cases {
        let o = Command::new("bash")
            .arg("-c")
            .arg("printf '%b' \"$1\"")
            .arg("bash")
            .arg(&c.text)
            .output()
            .unwrap_or_else(|e| panic!("escape pin: bash could not be run: {e}"));
        assert!(
            o.status.success(),
            "escape pin: bash printf failed on case {:?}: {}",
            c.text,
            String::from_utf8_lossy(&o.stderr)
        );
        out.push(hex(&o.stdout));
    }
    Some(out)
}

fn read_golden(want: usize) -> Vec<String> {
    let path = golden_path();
    let src = std::fs::read_to_string(&path).unwrap_or_else(|e| {
        panic!(
            "escape pin: bash is not usable and the golden fixture {} cannot be \
             read ({e}); the fixture is the reference in this mode, so its \
             absence is a failure, not a skip. Regenerate it with the command \
             in src/fb_escape_pin.rs",
            path.display()
        )
    });
    let mut lines: Vec<String> = src.split('\n').map(str::to_string).collect();
    if lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    assert_eq!(
        lines.len(),
        want,
        "escape pin: {} has {} lines for {} matrix cases; refresh it with the \
         command in src/fb_escape_pin.rs",
        path.display(),
        lines.len(),
        want
    );
    lines
}

fn compare(cases: &[Case], device: &[String], reference: &[String], what: &str) {
    assert_eq!(
        device.len(),
        cases.len(),
        "escape pin: the decoder produced {} lines for {} cases",
        device.len(),
        cases.len()
    );
    assert_eq!(
        reference.len(),
        cases.len(),
        "escape pin: {what} produced {} lines for {} cases",
        reference.len(),
        cases.len()
    );
    let mut bad = Vec::new();
    for (i, c) in cases.iter().enumerate() {
        if device[i] != reference[i] {
            let show = |s: &str| {
                if s.is_empty() {
                    "<empty>".to_string()
                } else {
                    s.to_string()
                }
            };
            bad.push(format!(
                "  case {} [{}] {:?}\n    {what}: {}\n    device: {}",
                i + 1,
                c.group,
                c.text,
                show(&reference[i]),
                show(&device[i])
            ));
        }
    }
    assert!(
        bad.is_empty(),
        "escape pin: {} of {} cases diverge between fb_frame_b and {what}\n{}",
        bad.len(),
        cases.len(),
        bad.join("\n")
    );
}

/// The exemption list is only honest while the matrix really excludes each
/// construct. A `\u` case added to the table must fail here (and be either
/// implemented or listed), never drift into the comparison.
#[test]
fn escape_matrix_excludes_the_documented_out_of_grammar_constructs() {
    let cases = read_cases();
    for (needle, why) in EXEMPT_CONSTRUCTS {
        assert!(
            !cases.iter().any(|c| c.text.contains(needle)),
            "escape pin: the matrix contains {needle:?}, which is exempt because: {why}. \
             Either implement it and delete the exemption, or keep it out of matrix.txt"
        );
    }
}

/// `fb_frame_b`'s escape grammar, against real bash when it is present and
/// against the checked-in bash-captured golden when it is not.
#[test]
fn fb_frame_b_escape_grammar_matches_bash_printf() {
    let cases = read_cases();
    assert!(
        !cases.is_empty(),
        "escape pin: {} has no cases",
        matrix_path().display()
    );
    let device = device_hex(&cases);
    match bash_hex(&cases) {
        Some(live) => {
            let golden = read_golden(cases.len());
            if golden != live {
                let stale = golden
                    .iter()
                    .zip(&live)
                    .filter(|(g, l)| g != l)
                    .count();
                panic!(
                    "escape pin: {} is stale against live bash ({stale} of {} \
                     lines differ). The fixture is captured from bash, so a \
                     difference means the matrix changed or the fixture was \
                     hand-edited: refresh it with the command in \
                     src/fb_escape_pin.rs, never by copying the device's output",
                    golden_path().display(),
                    cases.len()
                );
            }
            eprintln!(
                "escape pin: {} cases vs live bash printf '%b'",
                cases.len()
            );
            compare(&cases, &device, &live, "bash printf '%b'");
        }
        None => {
            let golden = read_golden(cases.len());
            eprintln!(
                "escape pin: {} cases vs {} (bash not usable)",
                cases.len(),
                golden_path().display()
            );
            compare(&cases, &device, &golden, "bash-hex.golden");
        }
    }
}
