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
    // The differential's reference is real bash. Skipping is for a box that
    // does not have it at all; a bash that runs but disagrees is a failure.
    if Command::new("bash").arg("--version").output().is_err() {
        eprintln!(
            "SKIP fb0_device_contract_corpus: bash is not installed (the %b oracle needs it)"
        );
        return;
    }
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
    check_goldens(&cases);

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
    let raw_checked = stdout.contains(&format!(
        "escapes(raw): {escape_cases} cases match bash printf"
    ));
    // xxd is the raw layer's hex encoder. When it is genuinely absent the
    // harness says so rather than skipping silently as if it had compared;
    // the lifted layer above still proved the device bytes.
    let raw_skipped = stdout.contains("SKIP escapes(raw): xxd not installed");
    assert!(
        raw_checked || raw_skipped,
        "the raw-byte layer neither reported {escape_cases} cases nor said why it could not:\n{stdout}"
    );
}

/// The goldens are pins, not notes: `cases/golden.sha256` hashes every one, so
/// re-blessing a frame means editing the manifest in the same deliberate
/// change. The manifest is checked against the files on disk (a manifest that
/// lost a line must not agree with a golden that lost a case), and the goldens
/// are checked for the vacuous shapes a copy-paste produces: no surface size,
/// every asserted pixel the black background, or one frame reused by two
/// unrelated cases.
fn check_goldens(cases: &std::path::Path) {
    let manifest_path = cases.join("golden.sha256");
    let manifest = std::fs::read_to_string(&manifest_path)
        .unwrap_or_else(|e| panic!("cannot read {}: {e}", manifest_path.display()));
    let mut listed = std::collections::BTreeMap::new();
    for (n, line) in manifest.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let (hash, name) = line.split_once("  ").unwrap_or_else(|| {
            panic!(
                "{}:{}: want `<sha256>  <name>.golden`",
                manifest_path.display(),
                n + 1
            )
        });
        assert!(
            hash.len() == 64 && hash.chars().all(|c| c.is_ascii_hexdigit()),
            "{}:{}: {hash:?} is not a SHA-256",
            manifest_path.display(),
            n + 1
        );
        assert!(
            name.ends_with(".golden"),
            "{}:{}: {name:?} is not a golden",
            manifest_path.display(),
            n + 1
        );
        assert!(
            listed
                .insert(name.to_string(), hash.to_ascii_lowercase())
                .is_none(),
            "{}:{}: {name} is listed twice",
            manifest_path.display(),
            n + 1
        );
    }

    let mut on_disk = std::collections::BTreeMap::new();
    for entry in std::fs::read_dir(cases).expect("cases directory") {
        let path = entry.expect("case entry").path();
        if path.extension().and_then(|e| e.to_str()) == Some("golden") {
            let name = path
                .file_name()
                .expect("golden filename")
                .to_string_lossy()
                .into_owned();
            on_disk.insert(name, path);
        }
    }
    assert_eq!(
        listed.keys().cloned().collect::<Vec<_>>(),
        on_disk.keys().cloned().collect::<Vec<_>>(),
        "golden.sha256 must list exactly the goldens on disk"
    );

    let check = Command::new("sha256sum")
        .arg("-c")
        .arg("golden.sha256")
        .current_dir(cases)
        .output()
        .expect("run sha256sum (coreutils)");
    assert!(
        check.status.success(),
        "golden.sha256 does not match the goldens — if a frame changed on purpose, update the manifest:\n{}{}",
        String::from_utf8_lossy(&check.stdout),
        String::from_utf8_lossy(&check.stderr)
    );
    assert_eq!(
        String::from_utf8_lossy(&check.stdout)
            .matches(": OK")
            .count(),
        listed.len(),
        "sha256sum did not verify every listed golden"
    );

    // 11 and 12 deliberately share a frame: two different pending-world states
    // must converge on the same surface. Any other duplicate is a copy-paste
    // that makes one case vacuous, so a new one must be added here on purpose.
    const SHARED_FRAME: [&str; 2] = [
        "11-frame-beats-world.golden",
        "12-frame-beats-recorded.golden",
    ];
    let mut by_contents: std::collections::BTreeMap<String, Vec<String>> =
        std::collections::BTreeMap::new();
    for (name, path) in &on_disk {
        let text = std::fs::read_to_string(path)
            .unwrap_or_else(|e| panic!("cannot read {}: {e}", path.display()));
        let mut size = None;
        let mut asserts_pixels = false;
        let mut asserts_non_background = false;
        let mut asserts_stdout = false;
        for (n, raw) in text.lines().enumerate() {
            let line = raw.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let (what, rest) = line.split_once(' ').unwrap_or((line, ""));
            match what {
                "size" => {
                    let mut dims = rest.split_whitespace();
                    let w: usize = dims
                        .next()
                        .and_then(|v| v.parse().ok())
                        .unwrap_or_else(|| panic!("{name}:{}: size needs W H", n + 1));
                    let h: usize = dims
                        .next()
                        .and_then(|v| v.parse().ok())
                        .unwrap_or_else(|| panic!("{name}:{}: size needs W H", n + 1));
                    assert!(w > 0 && h > 0, "{name}:{}: zero-sized surface", n + 1);
                    size = Some((w, h));
                }
                "all" | "row" | "px" => {
                    asserts_pixels = true;
                    let color = rest.split_whitespace().last().unwrap_or("");
                    assert!(
                        color.len() == 6 && color.chars().all(|c| c.is_ascii_hexdigit()),
                        "{name}:{}: {color:?} is not RRGGBB",
                        n + 1
                    );
                    asserts_non_background |= color != "000000";
                }
                "stdout" => asserts_stdout = true,
                other => panic!("{name}:{}: unknown golden clause {other:?}", n + 1),
            }
        }
        assert!(
            asserts_pixels || asserts_stdout,
            "{name}: the golden asserts nothing"
        );
        if asserts_pixels {
            assert!(
                size.is_some(),
                "{name}: pixel clauses need a `size W H` clause"
            );
            assert!(
                asserts_non_background,
                "{name}: every asserted pixel is the black background — a vacuous frame"
            );
        }
        by_contents.entry(text).or_default().push(name.clone());
    }
    for names in by_contents.values().filter(|names| names.len() > 1) {
        let mut names: Vec<&str> = names.iter().map(String::as_str).collect();
        names.sort_unstable();
        assert_eq!(names, SHARED_FRAME, "two cases share a golden frame");
    }
}
