//! `--check` verdicts: candidates accepted, vetoes named.
//!
//! Structural assertions (the verdict line + reason), not "no crash":
//! each case pins the exact classification docs/BASH-O4.md §4.3 promises.

use std::path::PathBuf;
use std::process::Command;

fn bin() -> PathBuf {
    PathBuf::from(env!("CARGO_BIN_EXE_bash-O4"))
}

fn check(body: &str) -> (String, i32) {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static N: AtomicUsize = AtomicUsize::new(0);
    let n = N.fetch_add(1, Ordering::SeqCst);
    // Unique dir per test: parallel tests share the process (and pid),
    // so a fixed path lets scripts overwrite each other mid-run.
    let d = std::env::temp_dir().join(format!("bo4ck{}-{n}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    let s = d.join("t.sh");
    std::fs::write(&s, body).unwrap();
    let out = Command::new(bin()).arg("--check").arg(&s).output().unwrap();
    let stdout = String::from_utf8_lossy(&out.stdout).into_owned();
    let rc = out.status.code().unwrap_or(1);
    let _ = std::fs::remove_dir_all(&d);
    (stdout, rc)
}

#[test]
fn squares_cfor_is_candidate() {
    let (o, rc) = check("#!/bin/bash\nfor ((i=0;i<1024;i++)); do a[$i]=$((i*i)); done\n");
    assert_eq!(rc, 0);
    assert!(o.contains("candidate sh_loop_main_0"), "{o}");
    assert!(o.contains("trips=1024"), "{o}");
    // The counts are now namespaced: this program is a GLSL candidate and
    // NOT a CUDA one (the CUDA candidacy wants a dynamic bound), so assert
    // both halves explicitly rather than a bare `CANDIDATES=`.
    assert!(o.contains("GLSL_CANDIDATES=1 GLSL_LOOPS=1"), "{o}");
    assert!(o.contains("CUDA_CANDIDATES=0"), "{o}");
}

#[test]
fn offloadable_shape_reports_a_cuda_candidate() {
    // Regression: `--check` used to print ONLY the GLSL candidacy and a bare
    // `CANDIDATES=`, so a program that offloads fine through `--gpu`
    // reported `CANDIDATES=0` — the flag actively misled.  This is the
    // bench squares-map shape (fill, then a masked sum), which the shell
    // path fuses into one reduction candidate.
    let (o, rc) = check(
        "#!/bin/bash\nn=$1\nfor ((i=0;i<n;i++)); do a[$i]=$((i*i)); done\n\
         s=0\nfor ((i=0;i<n;i++)); do s=$(((s + a[i]) & 0xFFFFFFFF)); done\n",
    );
    assert_eq!(rc, 0);
    assert!(
        o.contains("RED candidate") || o.contains("MAP candidate"),
        "the CUDA section must show the offloadable candidate:\n{o}"
    );
    assert!(
        !o.contains("CUDA_CANDIDATES=0"),
        "an offloadable shape must not report zero CUDA candidates:\n{o}"
    );
}

#[test]
fn brace_range_is_candidate() {
    let (o, rc) = check("#!/bin/bash\nfor i in {0..7}; do a[$i]=$((i+1)); done\n");
    assert_eq!(rc, 0);
    assert!(o.contains("candidate sh_loop_main_0"), "{o}");
    assert!(o.contains("GLSL_CANDIDATES=1"), "{o}");
}

#[test]
fn accumulate_is_scalar_carry_veto() {
    let (o, rc) = check("#!/bin/bash\ns=0\nfor i in {1..10}; do s=$((s+i)); done\n");
    assert_eq!(rc, 0);
    assert!(o.contains("veto") && o.contains("scalar-carry"), "{o}");
    assert!(o.contains("GLSL_CANDIDATES=0"), "{o}");
}

#[test]
fn echo_body_is_host_io_veto() {
    let (o, rc) = check("#!/bin/bash\nfor i in {1..10}; do echo $i; done\n");
    assert_eq!(rc, 0);
    assert!(o.contains("body-host-io"), "{o}");
}

#[test]
fn eval_body_is_effect_veto() {
    let (o, rc) = check("#!/bin/bash\nfor i in 1 2 3; do eval \"x=$i\"; done\n");
    assert_eq!(rc, 0);
    assert!(o.contains("veto"), "{o}");
}

#[test]
fn unknown_shader_id_errors() {
    let d = std::env::temp_dir().join(format!("bo4id{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    let s = d.join("t.sh");
    std::fs::write(&s, "#!/bin/bash\necho hi\n").unwrap();
    let out = Command::new(bin())
        .arg("--emit-shader")
        .arg("sh_loop_main_9")
        .arg(&s)
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(1));
    let _ = std::fs::remove_dir_all(&d);
}

#[test]
fn check_reports_fb_draw_sites() {
    let body = "#!/bin/bash\nW=8; H=8\nfb_clear 0\nfb_blocks \"0 0 0 1000 1000 1000 255 0 0 0 1\"\nfb_overlay \"1 1 2 2 0 255 0 128\"\nfb_overlay_flash \"2 2 2 2 0 0 255 64\"\nfb_present\n";
    let (o, rc) = check(body);
    assert_eq!(rc, 0, "{o}");
    assert!(o.contains("DRAW fb_blocks line="), "{o}");
    assert!(o.contains("DRAW fb_overlay line="), "{o}");
    assert!(o.contains("DRAW fb_overlay_flash line="), "{o}");
    assert!(o.contains("FB_DRAWS=3"), "{o}");
    assert!(o.contains("FB_DRAW_SITES=3"), "{o}");
    // The draws are named by CALL. `--check` used to answer with a count of
    // `_sh_gpu_*` split sites, which is what a program's C contains, not what
    // it draws — and it sent the last analysis looking for a swapchain.
    assert!(
        !o.contains("_sh_gpu_"),
        "--check must name fb_* draws, not count _sh_gpu_* sites:\n{o}"
    );
}

/// `--emit-shader <id>` on `body`: (stdout, stderr, exit code).
fn emit_shader(id: &str, body: &str) -> (String, String, i32) {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static N: AtomicUsize = AtomicUsize::new(0);
    let n = N.fetch_add(1, Ordering::SeqCst);
    let d = std::env::temp_dir().join(format!("bo4es{}-{n}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    let s = d.join("t.sh");
    std::fs::write(&s, body).unwrap();
    let out = Command::new(bin())
        .arg("--emit-shader")
        .arg(id)
        .arg(&s)
        .output()
        .unwrap();
    let _ = std::fs::remove_dir_all(&d);
    (
        String::from_utf8_lossy(&out.stdout).into_owned(),
        String::from_utf8_lossy(&out.stderr).into_owned(),
        out.status.code().unwrap_or(1),
    )
}

/// A program that names all three draws.
const DRAWS: &str = "#!/bin/bash\nW=8; H=8\nfb_clear 0\nfb_blocks \"0 0 0 1000 1000 1000 255 0 0 0 1\"\nfb_overlay \"1 1 2 2 0 255 0 128\"\nfb_overlay_flash \"2 2 2 2 0 0 255 64\"\nfb_present\n";

#[test]
fn emit_shader_overlay_flash_emits_the_pair_it_used_to_refuse() {
    // The regression this pins: the flash call exists, and the family is
    // looked up from the CALL, so the real call name emits the overlay pair.
    let (out, err, rc) = emit_shader("fb_overlay_flash", DRAWS);
    assert_eq!(rc, 0, "fb_overlay_flash must emit, refused with: {err}");
    assert!(out.contains("===== vertex (fb_overlay_flash)"), "{out}");
    assert!(out.contains("===== fragment (fb_overlay_flash)"), "{out}");
    // ... and it is the OVERLAY family, resolved through the same map the
    // draw finder uses, with the call as written at the dispatch site.
    assert!(out.contains("dispatch site fb_overlay_flash"), "{out}");
    assert!(!out.contains("no write to"), "{out}");
}

#[test]
fn retired_verb_spellings_are_refused_by_name() {
    // Retired means REMOVED, not aliased: neither the `fb-` spelling, the
    // bare family name, nor the old `/dev/fb0/<verb>` shape reaches a draw.
    for id in ["fb-overlay_flash", "fb-blocks", "blocks", "overlay_flash"] {
        let (out, err, rc) = emit_shader(id, DRAWS);
        assert_eq!(rc, 1, "{id} is retired and must refuse: {err}");
        assert!(out.is_empty(), "{id} must not emit a pair: {out}");
        let messages: Vec<&str> = err
            .lines()
            .filter(|l| l.contains("bash-O4: shader:"))
            .collect();
        assert_eq!(messages.len(), 1, "{id}: exactly one message: {err}");
        assert!(err.contains(&format!("{id:?}")), "{id} must be named: {err}");
        for v in ["fb_blocks", "fb_overlay", "fb_overlay_flash"] {
            assert!(err.contains(v), "the refusal must name {v}: {err}");
        }
        assert!(!err.contains("/dev/fb0/"), "{err}");
    }
}

#[test]
fn unknown_verb_names_the_accepted_draws() {
    let (_out, err, rc) = emit_shader("frobnicate", DRAWS);
    assert_eq!(rc, 1, "an unknown verb must refuse: {err}");
    assert!(err.contains("\"frobnicate\""), "the offending verb must be named: {err}");
    for v in ["fb_blocks", "fb_overlay", "fb_overlay_flash"] {
        assert!(err.contains(v), "the refusal must name {v}: {err}");
    }
    // One message, not a bare `unknown loop id` plus a second vocabulary line.
    assert_eq!(
        err.lines().filter(|l| l.contains("bash-O4: shader:")).count(),
        1,
        "{err}"
    );
    // The retired channel must not come back as the advertised vocabulary.
    assert!(!err.contains("/dev/fb0/"), "{err}");
    assert!(!err.contains("no write to"), "{err}");
}

#[test]
fn unknown_loop_id_also_names_the_draws() {
    // A caller who mistypes a non-fb id was told only `unknown loop id`; the
    // vocabulary is the one piece of information that answer needs.
    let (_out, err, rc) = emit_shader("sh_loop_main_9", DRAWS);
    assert_eq!(rc, 1, "{err}");
    for v in ["fb_blocks", "fb_overlay", "fb_overlay_flash"] {
        assert!(err.contains(v), "the refusal must name {v}: {err}");
    }
    assert!(!err.contains("/dev/fb0/"), "{err}");
}

/// `--emit-c` on `path` with `SH2_TRANSFORMS` set: (C source, stderr, rc).
fn emit_c_with_transforms(path: &std::path::Path, transforms: &str) -> (String, String, i32) {
    let out = Command::new(bin())
        .arg("--emit-c")
        .arg(path)
        .env("SH2_TRANSFORMS", transforms)
        .output()
        .unwrap();
    (
        String::from_utf8_lossy(&out.stdout).into_owned(),
        String::from_utf8_lossy(&out.stderr).into_owned(),
        out.status.code().unwrap_or(1),
    )
}

#[test]
fn retired_hexrun_spelling_is_refused_and_the_live_one_runs_the_pass() {
    // `fbdev-gpu-hexrun` claimed a GPU/verb channel the device does not have
    // (fb_gpu.c has no swapchain and no present). The pass itself is real but
    // device-independent — it recognizes a verified run-builder and emits the
    // shared RepeatStr node — so it was RENAMED, not aliased: the old spelling
    // is refused with a diagnostic naming the replacement and selects NOTHING.
    //
    // End to end, on the crate's real CLI: the witness is the run-builder the
    // pass was written for (a gallery program), so "accepted" means the
    // RepeatStr fill is IN the emitted C, not merely "no complaint".
    let witness = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../sh2perl/gallery/fb_gallery/hexstring-row-gpu-lift.sh");
    assert!(
        witness.exists(),
        "the run-builder witness is missing: {}",
        witness.display()
    );
    const FILL: &str = "fbdev-hexrun: unit repeated";

    // 1. The supported path: accepted, and the pass runs on the witness.
    let (c, err, rc) = emit_c_with_transforms(&witness, "fbdev-hexrun");
    assert_eq!(rc, 0, "{err}");
    assert!(
        !err.contains("is retired"),
        "the live name must not be refused: {err}"
    );
    assert!(
        c.contains(FILL),
        "fbdev-hexrun must still emit the RepeatStr fill:\n{err}"
    );

    // 2. The retired spelling: refused BY NAME, naming the replacement...
    let (c, err, _rc) = emit_c_with_transforms(&witness, "fbdev-gpu-hexrun");
    assert!(
        err.contains(
            "sh2: `fbdev-gpu-hexrun` is retired; use `fbdev-hexrun` (the pass does not run under the old name)"
        ),
        "the retired spelling must be refused with the replacement named: {err}"
    );
    // ... and it selects nothing: the pass's fill is absent from the C, so a
    // stale invocation cannot keep the retired name looking alive.
    assert!(
        !c.contains(FILL),
        "the retired spelling must not silently select fbdev-hexrun:\n{c}"
    );
}

#[test]
fn emit_shader_accepts_fb_draw_verbs() {
    let d = std::env::temp_dir().join(format!("bo4em{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    let s = d.join("t.sh");
    std::fs::write(
        &s,
        "#!/bin/bash\nW=8; H=8\nfb_clear 0\nfb_blocks \"0 0 0 1000 1000 1000 255 0 0 0 1\"\nfb_overlay \"1 1 2 2 0 255 0 128\"\nfb_overlay_flash \"2 2 2 2 0 0 255 64\"\nfb_present\n",
    )
    .unwrap();
    for v in ["fb_blocks", "fb_overlay", "fb_overlay_flash"] {
        let out = Command::new(bin())
            .arg("--emit-shader")
            .arg(v)
            .arg(&s)
            .output()
            .unwrap();
        assert_eq!(
            out.status.code(),
            Some(0),
            "verb {v} should emit: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        let err = String::from_utf8_lossy(&out.stderr);
        assert!(
            !err.contains("/dev/fb0/"),
            "verb {v} error references /dev/fb0/: {err}"
        );
    }
    let _ = std::fs::remove_dir_all(&d);
}
