//! The fb0 device-contract corpus, run from `cargo test`.
//!
//! This is wiring, not a second harness: `tools/fb0_conformance/run.sh core`
//! owns the cases (`cases/NN-*.sh` + `.golden`), the refusal fixtures and the
//! `%b` differential against real bash, and this test hands it the binary
//! cargo just built and asserts its exit status.
//!
//! `core` is the self-contained half. The default `run.sh` invocation adds
//! the non-C section, which needs `otranspilerl-cli` from the sibling crate
//! and therefore cannot be assumed in a clean `bash-o4` checkout.
//!
//! Every case runs with `FBWIN=off` (set by run.sh), so nothing here opens a
//! window; a frame is read back through `cat /dev/fb0`, the read side of the
//! same contract.

use std::path::PathBuf;
use std::process::Command;

#[test]
fn fb0_device_contract_corpus() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let runner = root.join("tools").join("fb0_conformance").join("run.sh");
    assert!(
        runner.is_file(),
        "the fb0 corpus is missing: {}",
        runner.display()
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
}
