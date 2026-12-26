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
const MIN_PROGRAMS: usize = 21;
const MIN_ESCAPE_CASES: usize = 51;
const MIN_PIXEL_GOLDENS: usize = 14;
/// The exact core total: the original 197 checks, the fourteen whole-frame
/// pixel goldens, the nine damage-parity checks (seven `SH2_FB_DAMAGE` states
/// x frames 1/2/4 on the GPU-vs-CPU gate, plus the two written-frame-vs-
/// pending-world arms), the four damage-class fixture pairs (a program
/// plus its whole-frame golden for CRT, corrupt, crack and flash), the
/// treasure-placement pin (the level's board must carry `TREASURE_TOTAL`
/// `?` cells — no pixel golden can see that, since frame 1 has no treasure
/// cell on screen) and the HUD pin (a rendered frame must carry real HUD
/// colours). A section that stops running still exits 0, so pin the sum
/// rather than only the individual cases it was meant to test.
const EXPECTED_CORE_CHECKS: usize = 230;

/// The total is the sum of the counts in the final verdict. The all-pass form
/// has one count; the oracle-unavailable form separates passes and SKIPs, but
/// their sum is still the full corpus, so a skipped layer cannot silently make
/// the total look smaller.
fn core_total(verdict: &str) -> usize {
    verdict
        .split(|c: char| !c.is_ascii_digit())
        .filter_map(|word| word.parse::<usize>().ok())
        .sum()
}

#[test]
fn core_total_counts_pass_and_skip_forms() {
    assert_eq!(
        core_total("== fb0 conformance: 230 checks, all pass =="),
        EXPECTED_CORE_CHECKS
    );
    assert_eq!(
        core_total("== fb0 conformance: 179 checks pass, 51 SKIP (oracle unavailable) =="),
        EXPECTED_CORE_CHECKS
    );
}

/// The retirement must stay retired. `fb_gpu_present_frame` and
/// `fb_gpu_readback` were stubs that returned 0 while their comments promised
/// a swapchain, and that phantom surface is what sent an earlier analysis off
/// to "wire up a swapchain". The real channel is the offscreen render plus a
/// readback into the device surface (`bash_o4_fb_gpu_readback_bgrx`), and
/// `fb_gpu_active` is a real flag (`return G_active`), so neither name may
/// come back into the runtime headers or the GPU path the corpus drives.
#[test]
fn no_phantom_present_or_readback_entry_points() {
    let rt = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../sh2perl/runtime");
    for file in ["fb_gpu.h", "fb_gpu.c", "fbdev.h"] {
        let path = rt.join(file);
        let src = std::fs::read_to_string(&path)
            .unwrap_or_else(|e| panic!("cannot read {}: {e}", path.display()));
        for banned in ["fb_gpu_present_frame", "fb_gpu_readback("] {
            assert!(
                !src.contains(banned),
                "{} still mentions {banned:?}: that entry point is a retired stub \
                 (see bash-o4/CHANGELOG.md, the no-phantom-present/readback entry). \
                 The GPU path renders offscreen and reads back with \
                 bash_o4_fb_gpu_readback_bgrx; do not reintroduce a present/readback \
                 surface the code does not implement",
                path.display()
            );
        }
    }
}

#[test]
fn fb0_device_contract_corpus() {
    // The differential's reference is real bash. A missing bash, or a `bash`
    // on PATH that cannot run `-c`, must be an explicit failure that names
    // bash — never a green run with an oracle that never compared anything.
    match Command::new("bash").args(["-c", "printf %s ok"]).output() {
        Err(e) => panic!("fb0 corpus cannot run: bash is not installed (the %b oracle needs it): {e}"),
        Ok(o) if o.stdout != b"ok" => panic!(
            "fb0 corpus cannot run: `bash` on PATH is not a usable bash (`bash -c` printed {:?}, want \"ok\"): {}",
            String::from_utf8_lossy(&o.stdout),
            String::from_utf8_lossy(&o.stderr)
        ),
        Ok(_) => {}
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
    let pixel_cases = check_pixel_goldens(&cases);

    let bin = std::env::var("CARGO_BIN_EXE_bash-O4").unwrap_or_else(|_| {
        root.join("target")
            .join(if cfg!(debug_assertions) { "debug" } else { "release" })
            .join("bash-O4")
            .to_string_lossy()
            .into_owned()
    });
    let out = Command::new("bash")
        .arg(&runner)
        .arg("core")
        .env("BASH_O4_BIN", bin)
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
    // A checker that could not compare must not read as a pass: the final
    // verdict is either `all pass` or an explicit `SKIP` with a count. A run
    // that skipped the raw oracle must not claim the cases matched.
    let verdict = stdout
        .lines()
        .rev()
        .find(|l| l.contains("== fb0 conformance:"))
        .unwrap_or("");
    assert!(
        verdict.contains("all pass") || verdict.contains("SKIP"),
        "the corpus exited 0 without a verdict that accounts for every check:\n{stdout}"
    );
    // A successful status is not enough: a section that quietly stops running
    // (CLI vocabulary, tiling, non-C refusal) lowers the check count but can
    // still exit 0. Pin the total so that disappearance is a failure.
    let reported_total = core_total(verdict);
    assert_eq!(
        reported_total, EXPECTED_CORE_CHECKS,
        "the corpus reported {reported_total} checks, want {EXPECTED_CORE_CHECKS}; a section disappeared or the pinned total is stale:\n{stdout}"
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
        stdout.contains(&format!("matrix: {escape_cases} cases across ")),
        "the escape matrix did not report its case count per construct:\n{stdout}"
    );
    let raw_checked = stdout.contains(&format!(
        "escapes(raw): {escape_cases} cases match bash printf"
    ));
    // xxd or bash absent (or a bash that cannot run `-c`) leaves the raw
    // layer UNCOMPARED. The harness must say which tool is missing and how
    // many cases it skipped; the lifted layer above still proved the device
    // bytes, and the verdict above carries the SKIP.
    let raw_skip_line = stdout
        .lines()
        .find(|l| l.trim_start().starts_with("SKIP escapes(raw):"));
    if let Some(line) = raw_skip_line {
        assert!(
            line.contains("xxd") || line.contains("bash"),
            "the raw skip must name the missing tool:\n{line}"
        );
        assert!(
            line.contains(&format!("{escape_cases} decoder-byte cases")),
            "the raw skip must name the case count it did not compare:\n{line}"
        );
    }
    assert!(
        raw_checked || raw_skip_line.is_some(),
        "the raw-byte layer neither reported {escape_cases} cases nor said why it could not:\n{stdout}"
    );
    // The raw-frame section is part of the same verdict: every listed case
    // must have compared a whole capture against its committed golden. A
    // section that did not run (or quietly dropped a case) fails here.
    assert!(
        stdout.contains(&format!(
            "pixels: {pixel_cases} frames compared, 0 goldens missing, 0 captures missing ({pixel_cases} cases listed)"
        )),
        "the pixel-golden section did not report all {pixel_cases} cases with no missing inputs:\n{stdout}"
    );
    let pixels_ok = stdout
        .lines()
        .filter(|l| l.trim_start().starts_with("ok   pixels["))
        .count();
    assert_eq!(
        pixels_ok, pixel_cases,
        "the pixel-golden section compared {pixels_ok} of {pixel_cases} cases:\n{stdout}"
    );
}

/// The raw-frame goldens are pins too, but unlike the clause goldens they
/// cannot be diffed by eye: each is the exact BGRA capture of one case. The
/// list is committed data, so a missing golden (or a case deleted from the
/// list) is a failing test, not a shorter green run. Each golden must also be
/// the size its own program's `fb_open W H` asks for, which keeps an ambient
/// display size out of the fixtures.
fn check_pixel_goldens(cases: &std::path::Path) -> usize {
    let list_path = cases.join("pixels.list");
    let list = std::fs::read_to_string(&list_path)
        .unwrap_or_else(|e| panic!("cannot read {}: {e}", list_path.display()));
    let names: Vec<&str> = list
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    assert!(
        names.len() >= MIN_PIXEL_GOLDENS,
        "the pixel corpus must keep at least {MIN_PIXEL_GOLDENS} cases, found {}",
        names.len()
    );

    let mut seen = std::collections::BTreeSet::new();
    let mut constant = Vec::new();
    for name in &names {
        let golden = cases.join(format!("{name}.pixels"));
        let bytes = std::fs::read(&golden)
            .unwrap_or_else(|e| panic!("missing pixel golden {}: {e}", golden.display()));
        let source = std::fs::read_to_string(cases.join(format!("{name}.sh")))
            .unwrap_or_else(|e| panic!("{name}: cannot read its program: {e}"));
        let (w, h) = source
            .lines()
            .find_map(|line| {
                let rest = line.trim().strip_prefix("fb_open ")?;
                let mut dims = rest.split_whitespace();
                Some((
                    dims.next()?.parse::<usize>().ok()?,
                    dims.next()?.parse::<usize>().ok()?,
                ))
            })
            .unwrap_or_else(|| panic!("{name}: no `fb_open W H` to derive the golden size from"));
        assert_eq!(
            bytes.len(),
            w * h * 4,
            "{name}: pixel golden is {} bytes, want {w}x{h}x4 = {} (geometry comes from the program, not a display)",
            bytes.len(),
            w * h * 4
        );
        assert!(
            bytes.iter().any(|&b| b != 0),
            "{name}: pixel golden is an all-zero frame — a vacuous pin"
        );
        assert!(
            seen.insert(bytes.clone()),
            "{name}: pixel golden duplicates another case — a copy-paste, not a pin"
        );
        let first = &bytes[..4];
        if bytes.chunks_exact(4).all(|px| px == first) {
            constant.push(*name);
        }
    }
    // 01-clear is the one case whose frame is meant to be a single colour.
    // A constant frame anywhere else would pin only "something was drawn",
    // so it is a deliberate list edit, not a side effect of adding a case.
    assert_eq!(
        constant,
        ["01-clear"],
        "only the clear case may have a constant pixel golden"
    );
    names.len()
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
