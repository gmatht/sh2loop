//! The fb0 device-contract corpus, run from `cargo test`.
//!
//! This is wiring, not a second harness: `tools/fb0_conformance/run.sh core`
//! owns the cases (`cases/NN-*.sh` + `.golden`), the refusal fixtures and the
//! `%b` differential against real bash, and this test hands it the binary
//! cargo just built and asserts its exit status.
//!
//! `core` is the whole corpus, including the non-C section: that needs
//! `otranspilerl-cli` from the sibling crate (auto-detected, or pointed at
//! with `OTRANSPILERL_CLI=`), and a missing CLI FAILS rather than skipping.
//!
//! Every case runs with `FBWIN=off` (set by run.sh), so nothing here opens a
//! window; a frame is read back through `cat /dev/fb0`, the read side of the
//! same contract.

use std::path::PathBuf;
use std::process::Command;

/// The corpus must not silently shrink. The harness reports its own counts,
/// and these floors turn a deleted case (or a matrix line that stopped being
/// read) into a failing test instead of a smaller green run. They are the
/// corpus's current size: lowering either is a deliberate edit, not a side
/// effect of removing a case.
const MIN_PROGRAMS: usize = 17;
const MIN_ESCAPE_CASES: usize = 51;

#[test]
fn fb0_device_contract_corpus() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let runner = root.join("tools").join("fb0_conformance").join("run.sh");
    assert!(
        runner.is_file(),
        "the fb0 corpus is missing: {}",
        runner.display()
    );

    // What the harness is about to run, counted here too: every pixel case
    // is a program file, and the matrix has one case per line the harness
    // runs — non-empty, first byte not `#` (an indented comment is a case to
    // run.sh, so it is a case here). Both escape layers read the same table.
    let cases = root.join("tools").join("fb0_conformance").join("cases");
    let mut programs = 0usize;
    for entry in std::fs::read_dir(&cases).expect("cases directory") {
        let path = entry.expect("case entry").path();
        if path.extension().and_then(|e| e.to_str()) == Some("sh") {
            programs += 1;
        }
    }
    assert!(
        programs >= MIN_PROGRAMS,
        "the corpus must keep at least {MIN_PROGRAMS} pixel programs, found {programs}"
    );
    let matrix = std::fs::read_to_string(cases.join("escapes").join("matrix.txt"))
        .expect("the %b escape matrix");
    let escape_cases = matrix
        .lines()
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .count();
    assert!(
        escape_cases >= MIN_ESCAPE_CASES,
        "the %b matrix must keep at least {MIN_ESCAPE_CASES} cases, found {escape_cases}"
    );

    let out = Command::new("bash")
        .arg(&runner)
        .arg("core")
        .env("BASH_O4_BIN", env!("CARGO_BIN_EXE_bash-O4"))
        .current_dir(&root)
        .output()
        .expect("could not start the fb0 conformance corpus");

    let stdout = String::from_utf8_lossy(&out.stdout);
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert!(
        out.status.success(),
        "fb0 conformance failed ({})\n---- stdout ----\n{stdout}\n---- stderr ----\n{stderr}",
        out.status
    );
    // A checker that could not compare must not read as a pass: the corpus
    // prints this line only after every section has run to its end.
    assert!(
        stdout.contains("== fb0 conformance:") && stdout.contains("all pass"),
        "the corpus exited 0 without its verdict line:\n{stdout}"
    );
    // The harness must have run every case this test found on disk — not a
    // subset that happens to pass. Both escape layers read the same matrix.
    assert!(
        stdout.contains(&format!("== fb0 device-contract corpus ({programs} programs,")),
        "the corpus did not report all {programs} programs:\n{stdout}"
    );
    let lifted = stdout
        .lines()
        .filter(|l| l.trim_start().starts_with("ok   escape["))
        .count();
    assert_eq!(
        lifted, escape_cases,
        "the lifted %b layer ran {lifted} of {escape_cases} matrix cases:\n{stdout}"
    );
    assert!(
        stdout.contains(&format!(
            "escapes(raw): {escape_cases} cases match bash printf"
        )),
        "the raw-byte layer did not report {escape_cases} cases:\n{stdout}"
    );
}
