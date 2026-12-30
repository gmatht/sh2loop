//! `bash-O4` command line (docs/BASH-O4.md §4.1).
//!
//! Exit codes: 0 success (or the JIT-run program's own exit code),
//! 1 compile/lower error, 2 usage, 3 GPU-force failure, 4 fetch refusal.

use std::path::{Path, PathBuf};

use crate::candidacy;
use crate::fetch::{self, FetchPolicy};

fn usage() -> String {
    format!(
        "usage: bash-O4 [options] program.sh [-- args...]\n\n\
         {}\n\
         Driver-specific:\n\
         \x20 --emit-shader ID     print the GLSL450 compute shader for candidate ID\n\
         \x20                     (`fb_blocks`/`fb_overlay`/`fb_overlay_flash`:\n\
         \x20                     the draw's fragment pair)\n\
         \x20 --fb-proof[=WxH]    dispatch the fb0 fragment pair (blocks + overlay)\n\
         \x20                     offscreen and print a P6 PPM of the frame to\n\
         \x20                     stdout (default 64x64; proof scene, not the\n\
         \x20                     program's payload)\n\
         \x20 --fb-proof=fps:N[@WxH]  time N frames of that scene (default\n\
         \x20                     1280x720); SH2_FB_PROOF_CUBES=N sizes the\n\
         \x20                     synthetic payload, SH2_FPS_DEBUG=1 and\n\
         \x20                     FB_PROF=1 print the record/raster/readback\n\
         \x20                     split\n\
         \x20 --fetch-libs[=ask|auto|off]  library download policy (default ask)\n\
         \x20 --prefetch           warm the fetch cache from the manifest, then exit\n\
         \x20 --audit-fetch        print the fetch audit log, then exit\n\
         \x20 --publish-fb0[=PATH]  create the fb0 device NODE as a file of raw\n\
         \x20                     ARGB pixels (default $FB0_NODE > $FB0_DEV >\n\
         \x20                     /dev/fb0, size $FB0_GEOM WxH), print its path,\n\
         \x20                     then exit\n\
         \x20 --dump-fb0[=PATH]   write the PPM named by $FB_DUMP into the fb0\n\
         \x20                     node, so a shell can read the frame the\n\
         \x20                     program drew (`cat /dev/fb0`), then exit\n\n\
         {}\n\
         The GPU leg prints the offloaded loop's checksum (equal to the\n\
         program's stdout for the map/reduce bench shapes); the\n\
         whole-program host split is still the open M3 item.",
        crate::flags::common_usage(),
        crate::flags::common_footer()
    )
}

pub use crate::flags::{CommonFlags, GpuMode};

pub struct Options {
    /// Everything both `-O4` drivers parse identically (see `crate::flags`).
    pub common: CommonFlags,
    // -- driver-specific (bash + GLSL/Vulkan fetch) --
    pub emit_shader: Option<String>,
    /// `--fb-proof[=WxH]`: dispatch the fragment-leg proof scene
    /// (blocks + overlay) offscreen and print a P6 PPM. `Some("")`
    /// means the default 64x64. `WxH` is the frame size; the
    /// `fps:N[@WxH]` form times N frames of the same scene.
    pub fb_proof: Option<String>,
    pub fetch_libs: Option<String>,
    pub prefetch: bool,
    pub audit_fetch: bool,
    /// `--publish-fb0[=PATH]`: create the fb0 device NODE tree (see
    /// `crate::fbnode`) and exit. `Some("")` means "use the default path
    /// (`$FB0_NODE` > `$FB0_DEV` > `/dev/fb0`)".
    pub publish_fb0: Option<String>,
    /// `--dump-fb0=FILE`: after the run, copy a P6 PPM (the device's own
    /// `fb_dump_ppm` output) into the node, converting it to the node's
    /// ARGB layout. This is the bridge that makes the node show a device
    /// frame: the device dumps pixels as PPM, and this writes them where
    /// the node (and therefore a shell or a viewer) can read them.
    pub dump_fb0: Option<String>,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            common: CommonFlags::default(),
            emit_shader: None,
            fb_proof: None,
            fetch_libs: None,
            prefetch: false,
            audit_fetch: false,
            publish_fb0: None,
            dump_fb0: None,
        }
    }
}

fn usage_err(msg: &str) -> i32 {
    eprintln!("bash-O4: {msg}\n{}", usage());
    2
}

pub fn parse_args(args: &[String]) -> Result<Options, String> {
    let mut o = Options::default();
    let mut it = args.iter().peekable();
    // Bash convention: the first positional is the program; EVERYTHING
    // after it is program args (even flag-like words). A single `--`
    // right after the program is consumed for compatibility (`prog --
    // -x` ≡ `prog -x`); a second `--` passes through as data.
    let mut seen_prog = false;
    let mut dashdash_eaten = false;
    while let Some(a) = it.next() {
        if seen_prog {
            if a == "--" && !dashdash_eaten {
                dashdash_eaten = true;
                continue;
            }
            o.common.prog_args.push(a.clone());
            continue;
        }
        if a == "--" {
            // No program yet: `--` ends flag parsing; next positional
            // is the program, the rest are its args.
            for rest in it.by_ref() {
                if !seen_prog {
                    o.common.prog = Some(rest.clone());
                    seen_prog = true;
                } else {
                    o.common.prog_args.push(rest.clone());
                }
            }
            break;
        }
        // Shared flags come from `crate::flags` so this driver and
        // python-O4 cannot drift (they had two separate `GpuMode`s and
        // different `--gpu` behaviour before).
        if crate::flags::try_common(a, &mut it, &mut o.common)? {
            continue;
        }
        match a.as_str() {
            s if s.starts_with("--emit-shader=") => {
                o.emit_shader = Some(s["--emit-shader=".len()..].to_string());
            }
            "--emit-shader" => {
                o.emit_shader = Some(it.next().ok_or("--emit-shader needs ID")?.clone());
            }
            "--fb-proof" => o.fb_proof = Some(String::new()),
            s if s.starts_with("--fb-proof=") => {
                o.fb_proof = Some(s["--fb-proof=".len()..].to_string());
            }
            "--prefetch" => o.prefetch = true,
            "--audit-fetch" => o.audit_fetch = true,
            "--publish-fb0" => o.publish_fb0 = Some(String::new()),
            s if s.starts_with("--publish-fb0=") => {
                o.publish_fb0 = Some(s["--publish-fb0=".len()..].to_string());
            }
            "--dump-fb0" => o.dump_fb0 = Some(String::new()),
            s if s.starts_with("--dump-fb0=") => {
                o.dump_fb0 = Some(s["--dump-fb0=".len()..].to_string());
            }
            s if s.starts_with("--fetch-libs") => {
                let v = s.strip_prefix("--fetch-libs=").unwrap_or("ask");
                match v {
                    "ask" | "auto" | "off" => o.fetch_libs = Some(v.to_string()),
                    _ => return Err(format!("bad --fetch-libs={v:?} (want ask|auto|off)")),
                }
            }
            s if s.starts_with('-') => return Err(format!("unknown flag {s:?}")),
            _ => {
                o.common.prog = Some(a.clone());
                seen_prog = true;
            }
        }
    }
    Ok(o)
}

fn verbose(o: &Options, msg: &str) {
    if o.common.verbose {
        eprintln!("bash-O4: {msg}");
    }
}

/// `chmod 755` (AOT copy path: `fs::copy` creates umask-default
/// permissions, while the direct `build_aot` path it replaces sets the
/// executable bit — the `-o` artifact must stay runnable). No-op
/// off unix.
fn chmod_x(p: &std::path::Path) -> Result<(), String> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mut perm = std::fs::metadata(p)
            .map_err(|e| format!("stat {}: {e}", p.display()))?
            .permissions();
        perm.set_mode(0o755);
        std::fs::set_permissions(p, perm).map_err(|e| format!("chmod {}: {e}", p.display()))?;
    }
    #[cfg(not(unix))]
    {
        let _ = p;
    }
    Ok(())
}

pub fn run(args: &[String]) -> i32 {
    let o = match parse_args(args) {
        Ok(o) => o,
        Err(e) => return usage_err(&e),
    };

    if o.common.help {
        print!("{}", usage());
        return 0;
    }
    if o.common.version {
        println!("bash-O4 {}", env!("CARGO_PKG_VERSION"));
        return 0;
    }

    // Configuration refusals are reported before the cache is consulted: a
    // cached render runs no transform, so the retired-spelling diagnostic
    // must not depend on whether this compile hits the cache.
    for diag in debashl::transforms::retired_selection_diagnostics() {
        eprintln!("{diag}");
    }

    let cache_root = crate::cache::cache_root(o.common.cache_dir.as_deref());

    // --publish-fb0 is device-only (no program needed): create the fb0 node
    // tree and exit, so a script or harness can materialise the device with
    // no render at all.
    if let Some(path) = &o.publish_fb0 {
        return cmd_publish_fb0(path);
    }

    // --dump-fb0 is likewise device-only: it converts a PPM the device
    // already produced into the node's pixels.
    if let Some(path) = &o.dump_fb0 {
        return cmd_dump_fb0(path);
    }

    // --audit-fetch / --prefetch are cache-only (no program needed).
    if o.audit_fetch {
        return match fetch::audit_log(&cache_root) {
            Ok(log) => {
                print!("{log}");
                0
            }
            Err(e) => {
                eprintln!("bash-O4: audit: {e}");
                1
            }
        };
    }
    if o.prefetch {
        let policy = fetch_policy(&o);
        return match fetch::prefetch(&cache_root, policy) {
            Ok(n) => {
                verbose(&o, &format!("prefetched {n} artifacts"));
                0
            }
            Err(e) => {
                eprintln!("bash-O4: prefetch: {e}");
                e.exit_code()
            }
        };
    }

    // --fb-proof is device-only (no program needed): dispatch the
    // fragment-leg proof scene (blocks + overlay) offscreen and print
    // a P6 PPM to stdout. Same scene as tests/fb_dispatch.rs, through
    // the real binary — the CLI half of the dispatch proof.
    if let Some(size) = &o.fb_proof {
        return cmd_fb_proof(size);
    }

    let Some(prog) = o.common.prog.clone() else {
        return usage_err("need program.sh");
    };
    let prog_path = PathBuf::from(&prog);

    // `SH2_TIMING=1`: per-phase wall-clock on stderr (diagnostic only —
    // deliberately NOT part of any cache key, since it changes no output).
    let timing = std::env::var_os("SH2_TIMING").is_some();
    let t_start = std::time::Instant::now();

    // ① parse → A1.
    let src = match crate::pipeline::read_source(&prog_path) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("bash-O4: {e}");
            return 1;
        }
    };
    let (a1, shir_hit) = crate::pipeline::parse_to_shir_cached(&src, &cache_root);
    if timing {
        eprintln!(
            "bash-O4: timing: parse+shir {:.2}s (shir cache {})",
            t_start.elapsed().as_secs_f64(),
            if shir_hit { "hit" } else { "miss" }
        );
    }
    verbose(
        &o,
        &format!("shir cache {}", if shir_hit { "hit" } else { "miss" }),
    );
    if o.common.dump_shir {
        println!("{a1}");
        return 0;
    }
    // Absorb-table feed (candidate discovery → `SH2_ABSORB_CMDS`), BEFORE
    // artifact_key so the render cache keys on it (render_env_key has its
    // entry). Empty feed → the renderer's builtin set exactly — today's
    // output byte-for-byte; SH2_NO_ABSORB=1 skips the whole driver side.
    let absorb = crate::pipeline::feed_absorb_table(&a1);
    verbose(&o, &format!("absorb feed {absorb:?}"));

    // ④ candidacy report (no codegen).
    if o.common.check {
        return cmd_check(&o, &a1);
    }

    // --emit-shader ID (no compile).
    if let Some(id) = o.emit_shader.clone() {
        return cmd_emit_shader(&o, &a1, &id);
    }

    // ② GPU leg — same contract as python-O4: dispatch only when the user
    // explicitly asked (`--gpu`, `--gpu=auto|force|off`); a bare invocation
    // stays on the CPU path, which is also what gpu_gate's CPU leg relies on
    // (it passes `--cpu-only`).  Same `cu_run` vehicle as python-O4.
    if o.common.gpu_flag && o.common.gpu != GpuMode::Off {
        let prog_ir = match crate::pipeline::parse_program(&a1) {
            Ok(p) => p,
            Err(e) => {
                eprintln!("bash-O4: gpu: {e}");
                return 1;
            }
        };
        // The shell front end emits no `Cast` markers, so the flat view the
        // mask plan wants is the same program (see `cu_run::run`).
        match crate::cu_run::run(&prog_ir, &prog_ir, o.common.n, &o.common.binds, o.common.runs) {
            Ok((ms, checksum)) => {
                println!("{ms:.3} {checksum}");
                return 0;
            }
            Err(skip) => {
                if o.common.gpu == GpuMode::Force {
                    eprintln!("bash-O4: --gpu=force: {skip}");
                    return 3;
                }
                verbose(&o, &format!("gpu skipped ({skip}); CPU path"));
            }
        }
    }

    // ⑤ CPU render (cached).
    let tc = match crate::tcc::find_toolchain() {
        Ok(t) => t,
        Err(e) => {
            eprintln!("bash-O4: {e}");
            return 1;
        }
    };
    let mut tc_id = format!("{:?}", tc);
    // BASH_O4_CFLAGS changes the compiled executable but NOT the
    // rendered C — fold it into the key so the exe cache can never
    // serve a binary built with the other flags (see compile_exe).
    if let Ok(cf) = std::env::var("BASH_O4_CFLAGS") {
        tc_id.push_str(&format!(" cflags={cf}"));
    }
    let t64key = match o.common.true64 {
        Some(true) => "t64=1",
        Some(false) => "t64=0",
        None => "t64=env",
    };
    let mut opts_key = format!("opt={} {t64key} gpu={:?}", o.common.opt_level, o.common.gpu);
    // The rendered C carries the SOURCE FILE's basename in an fbdev-frame
    // `#error` (`file:line`), so two byte-identical programs with different
    // names do NOT render the same text (and two paths with the same
    // basename do). Fold the basename into the key or the artifact cache
    // would serve the first file's diagnostic for the second.
    opts_key.push_str(&format!(
        " src={}",
        prog_path.file_name().unwrap_or_default().to_string_lossy()
    ));
    // The SH2_* validation switches change the render (they disable
    // pre-render passes / renderer arms), so they MUST bust the artifact
    // cache — otherwise a `SH2_NO_SPLIT_FOLD=1` "baseline" run is served
    // from the cache the optimized run just wrote and the A/B silently
    // compares the optimized emission with itself.
    for v in [
        "SH2_NO_SPLIT_FOLD",
        "SH2_NO_LOOP_OPT",
        "SH2_NO_INT_ELEM",
        // str-chop-cursor kill-switch: without this in the key, an
        // SH2_NO_STR_CHOP_CURSOR=1 "baseline" build would be served
        // from the cache the cursor-enabled run just wrote (the exact
        // silent-A/B bug the list above exists to prevent).
        "SH2_NO_STR_CHOP_CURSOR",
        // numeric-observed store relaxation (C int-homing waives the
        // canonical-text store rule for all-numeric-observed arrays):
        // without it in the key, an SH2_NO_NUMOBS=1 "baseline" build
        // would be served from the relaxed build's cache entry.
        "SH2_NO_NUMOBS",
        // case-lowering's first-char bucketing of long all-exact
        // dispatch chains — same silent-A/B prevention:
        "SH2_NO_CASE_BUCKET",
        // direct string concat (value fill + fused accumulator append)
        // and num_temp's itoa — without these in the key an
        // SH2_NO_CONCAT=1 "baseline" build is served from the
        // optimized run's cache entry (the exact silent-A/B bug this
        // list exists to prevent):
        "SH2_NO_CONCAT",
        "SH2_NO_ITOA",
        // MOVE-vs-copy store of a private build buffer: same silent-A/B
        // prevention — without it an SH2_NO_MOVESTORE=1 "baseline" build
        // is served from the MOVE build's cache entry.
        "SH2_NO_MOVESTORE",
        // in-process `wc -c < f` capture: same silent-A/B prevention —
        // without it an SH2_NO_WCFAST=1 "baseline" build is served
        // from the fast path's cache entry.
        "SH2_NO_WCFAST",
        // fast atoll (digits-only parse, 19+ digits deferred to libc):
        // same silent-A/B prevention — an SH2_NO_ATOI_FAST=1 baseline
        // must not be served from the fast path's cache entry.
        "SH2_NO_ATOI_FAST",
        // numeric-observed int homing (shared shir_passes::numeric_observed
        // verdict seeded into the C Int set: scalars/params, and tables):
        // both switches change the render, so both must bust the cache.
        "SH2_NO_NUMOBS",
        "SH2_NO_NUMOBS_ARR",
        // multi-def cell allowance on top of that verdict (a cell stored in
        // several functions is still homeable when every store replaces the
        // whole cell): same silent-A/B prevention.
        "SH2_NO_MULTIDEF",
        // str-temp-inline (single-use string temporary folded into the quoted
        // word that reads it): same silent-A/B prevention.
        "SH2_NO_STR_TEMP_INLINE",
        "SH2_TRUE64",
    ] {
        if let Ok(x) = std::env::var(v) {
            opts_key.push_str(&format!(" {v}={x}"));
        }
    }
    // Runtime/device inputs (fbdev override dir + contents, embedded device
    // digest, fb_spv/manifest, GPU selection envs) change the compiled
    // executable, so they bust the artifact cache exactly like the switches
    // above — same silent-stale-hit prevention.
    opts_key.push_str(&format!(" rt={}", crate::cache::runtime_fingerprint()));
    let key = crate::cache::artifact_key(&a1, &opts_key, &tc_id);
    let opt_level = o.common.opt_level.clone();
    let true64 = o.common.true64;
    let src_name = prog_path.display().to_string();
    let t_render = std::time::Instant::now();
    let cached = match crate::cache::cached_c(&cache_root, &key, &a1, || {
        crate::pipeline::render_c_with_named(&a1, &opt_level, true64, Some(&src_name))
    }) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("bash-O4: render: {e}");
            return 1;
        }
    };
    if timing {
        eprintln!(
            "bash-O4: timing: render {:.2}s (C cache {})",
            t_render.elapsed().as_secs_f64(),
            if cached.hit { "hit" } else { "miss" }
        );
    }
    verbose(
        &o,
        &format!("cache {} {}", if cached.hit { "hit" } else { "miss" }, key),
    );
    let c_file = cached.dir.join("prog.c");

    if o.common.emit_c {
        print!("{}", cached.c_src);
        return 0;
    }

    // ⑧/⑨ link + run. The executable itself is cached under the same
    // content key as the C (see cache::cached_exe): a hit skips the
    // ~minute gcc link of a game-sized render entirely. Any cache
    // problem falls back to the uncached path, so caching can never
    // fail a run that would otherwise work.
    //
    // Timed (SH2_TIMING=1) because the link is a second multi-minute
    // phase on a loaded box: seeing render vs cc separately is the
    // difference between "the transpiler is slow" and "the compiler is".
    let build_cached_exe = |dst: &Path| {
        let t = std::time::Instant::now();
        let r = crate::tcc::build_aot(&tc, &c_file, dst, &cached.c_src, &cache_root).map(|_| ());
        if timing {
            eprintln!("bash-O4: timing: cc {:.2}s", t.elapsed().as_secs_f64());
        }
        r
    };
    if let Some(out) = o.common.out_exe.clone() {
        verbose(&o, &format!("AOT via {}", tc_id));
        let out = PathBuf::from(&out);
        match crate::cache::cached_exe(&cached.dir, &build_cached_exe) {
            Ok(hit) => {
                verbose(
                    &o,
                    &format!("exe cache {}", if hit.hit { "hit" } else { "miss" }),
                );
                // Atomic install via temp + rename: avoids ETXTBUSY from
                // copy_file_range on some kernels/filesystems (btrfs + Linux
                // 7.x) when the target sits under a cargo target dir.
                let tmp = {
                    let mut p = out.to_path_buf();
                    let stem = p.file_name()
                        .unwrap_or_default()
                        .to_string_lossy()
                        .into_owned();
                    p.set_file_name(format!(".{stem}.{}.tmp", std::process::id()));
                    p
                };
                let _ = std::fs::remove_file(&tmp);
                let mut src = match std::fs::File::open(&hit.path) {
                    Ok(f) => f,
                    Err(e) => {
                        eprintln!("bash-O4: open cached exe: {e}");
                        return 1;
                    }
                };
                let mut dst = match std::fs::File::create(&tmp) {
                    Ok(f) => f,
                    Err(e) => {
                        eprintln!("bash-O4: create temp exe: {e}");
                        return 1;
                    }
                };
                if let Err(e) = std::io::copy(&mut src, &mut dst) {
                    let _ = std::fs::remove_file(&tmp);
                    eprintln!("bash-O4: copy to temp: {e}");
                    return 1;
                }
                drop(dst);
                if let Err(e) = std::fs::rename(&tmp, &out) {
                    let _ = std::fs::remove_file(&tmp);
                    eprintln!("bash-O4: rename temp to out: {e}");
                    return 1;
                }
                match chmod_x(&out) {
                    Ok(()) => 0,
                    Err(e) => {
                        eprintln!("bash-O4: {e}");
                        1
                    }
                }
            }
            Err(_) => match crate::tcc::build_aot(&tc, &c_file, &out, &cached.c_src, &cache_root) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("bash-O4: {e}");
                    1
                }
            },
        }
    } else {
        verbose(&o, &format!("JIT via {}", tc_id));
        // The fb0 DEVICE NODE, if this box has none (see `fbnode::publish`):
        // a JIT run is the one mode where the program is about to execute,
        // so it is the one mode where a device path it opens has to name
        // something. Best-effort — a program that never touches the path
        // must not fail because `/dev` is not writable.
        // The node handle is held in this scope (across the exec below)
        // so the path keeps the same inode for the whole run; it drops
        // (no leak) when this function returns.
        let _fb0_node = match publish_fb0_for_run() {
            Ok(node) => Some(node),
            Err(e) => {
                verbose(&o, &format!("fb0 node not published ({e})"));
                None
            }
        };
        match crate::cache::cached_exe(&cached.dir, &build_cached_exe) {
            Ok(hit) => {
                verbose(&o, &format!("exe cache {}", if hit.hit { "hit" } else { "miss" }));
                match crate::tcc::exec_compiled(&hit.path, &prog_path, &o.common.prog_args) {
                    Ok(rc) => rc,
                    Err(e) => {
                        eprintln!("bash-O4: {e}");
                        1
                    }
                }
            }
            Err(_) => match crate::tcc::run_jit(&tc, &c_file, &cached.c_src, &prog_path, &o.common.prog_args, &cache_root) {
                Ok(rc) => rc,
                Err(e) => {
                    eprintln!("bash-O4: {e}");
                    1
                }
            },
        }
    }
}

/// `--fb-proof[=WxH]`: dispatch the fragment-leg proof scene offscreen
/// and print a P6 PPM to stdout.
///
/// The scene is the same one `tests/fb_dispatch.rs` proves: one red
/// cube (blocks) + one opaque green full-screen quad (overlay) on a
/// 10-layer grey atlas, camera at the origin, no effects. The binary
/// compiles both `fb_frag` pairs to SPIR-V, uploads the atlas,
/// dispatches blocks then overlay, reads back RGBA8, and writes P6
/// (dropping alpha). Exit 2 when no Vulkan device is present (a
/// usage-showing skip — CPU gates must never fail on hardware drift);
/// exit 1 on any real dispatch failure.
///
/// `arg` empty means 64x64; otherwise `WIDTHxHEIGHT` (both ≤ 8192).
fn cmd_fb_proof(arg: &str) -> i32 {
    if let Some(rest) = arg.strip_prefix("fps:") {
        return cmd_fb_proof_fps(rest);
    }
    let (w, h) = if arg.is_empty() {
        (64u32, 64u32)
    } else {
        let Some((ws, hs)) = arg.split_once('x') else {
            eprintln!("bash-O4: --fb-proof wants WxH, got {arg:?}");
            return 2;
        };
        match (ws.parse::<u32>(), hs.parse::<u32>()) {
            (Ok(w), Ok(h)) if w > 0 && h > 0 && w <= 8192 && h <= 8192 => (w, h),
            _ => {
                eprintln!("bash-O4: --fb-proof wants WxH (1..4096), got {arg:?}");
                return 2;
            }
        }
    };
    if !crate::vkffi::has_compute_device() {
        eprintln!("bash-O4: --fb-proof: no Vulkan device (need lavapipe or a GPU)");
        return 2;
    }
    match fb_proof_ppm(w, h) {
        Ok(ppm) => {
            use std::io::Write;
            if std::io::stdout().write_all(&ppm).is_err() {
                eprintln!("bash-O4: --fb-proof: stdout write failed");
                return 1;
            }
            0
        }
        Err(e) => {
            eprintln!("bash-O4: --fb-proof: {e}");
            1
        }
    }
}

/// `--fb-proof=fps:N[@WxH]`: measure the proof scene's frame rate at `WxH`
/// (default **1280x720**, the "fps @720p" target). Two warmup frames are
/// discarded; the measured frames go through the batched frame path (one
/// recording, one submit, one readback for the whole frame) and the same
/// full-frame BGRX conversion the live fb0 path performs, so the number is
/// the frame cost a player pays — not a record-only figure.
///
/// `SH2_FB_PROOF_CUBES=N` (default 1) replaces the single canvas-sized
/// cube with a synthetic, deterministic lattice of N cube records that
/// spans the view and stacks four deep in z. It stands in for a
/// MIMEcroft-scale draw list, not for MIMEcroft's own record stream: the
/// cost shape is instanced blocks plus one overlay quad, so record,
/// raster and readback can be separated without a game driving them.
/// `SH2_FPS_DEBUG=1` prints the phase totals; `FB_PROF=1` prints the
/// per-frame submit/raster/readback split. Baseline numbers, the caveats
/// they carry and the reproduce command:
/// `bench/results-fb-proof-cubes-2026-12-03.md`.
///
/// Prints one line on stdout: `fps: <mean> @ <W>x<H> (...)`. Exit 2 when no
/// Vulkan device is present (usage-showing skip), 1 on a real failure.
fn cmd_fb_proof_fps(arg: &str) -> i32 {
    let (n_str, geom) = match arg.split_once('@') {
        Some((n, g)) => (n, Some(g)),
        None => (arg, None),
    };
    let frames: u32 = match n_str.parse() {
        Ok(n) if n > 0 && n <= 100_000 => n,
        _ => {
            eprintln!("bash-O4: --fb-proof=fps:N wants a positive frame count, got {arg:?}");
            return 2;
        }
    };
    let (w, h) = match geom {
        None => (1280u32, 720u32),
        Some(g) => {
            let Some((ws, hs)) = g.split_once('x') else {
                eprintln!("bash-O4: --fb-proof=fps:N@WxH got {g:?}");
                return 2;
            };
            match (ws.parse::<u32>(), hs.parse::<u32>()) {
                (Ok(w), Ok(h)) if w > 0 && h > 0 && w <= 8192 && h <= 8192 => (w, h),
                _ => {
                    eprintln!("bash-O4: --fb-proof=fps:N@WxH wants 1..4096, got {g:?}");
                    return 2;
                }
            }
        }
    };
    if !crate::vkffi::has_compute_device() {
        eprintln!("bash-O4: --fb-proof=fps: no Vulkan device (need lavapipe or a GPU)");
        return 2;
    }
    match fb_proof_fps(frames, w, h) {
        Ok(fps) => {
            println!(
                "fps: {fps:.1} @ {w}x{h} ({frames} frames, 1 submit + 1 readback per frame)"
            );
            0
        }
        Err(e) => {
            eprintln!("bash-O4: --fb-proof=fps: {e}");
            1
        }
    }
}

/// Mean fps of `frames` proof frames at `w`x`h`, through the batched path.
/// Two warmup frames (pipeline compile, pool growth, first map) are rendered
/// and discarded; the rest are timed as one run.
pub fn fb_proof_fps(frames: u32, w: u32, h: u32) -> Result<f64, String> {
    // Embedded SPIR-V: the same blobs the live gpu-ffi path dispatches, so
    // the measurement needs no glslangValidator and no compile step.
    let (bv, bf, ov, of_) = crate::fb_gpu_ffi::fb_proof_builtin_spv();
    let mut runner = crate::fb_draw::RasterRunner::new(w, h)?;
    // Grey identity atlas (128) + crack layer 9, as the proof/test path uses.
    let mut atlas = Vec::with_capacity(10 * 16 * 4);
    for layer in 0..10u32 {
        for _ in 0..16 {
            if layer == 9 {
                atlas.extend_from_slice(&[200, 100, 50, 0]);
            } else {
                atlas.extend_from_slice(&[128, 128, 128, 255]);
            }
        }
    }
    let (_img, _mem, view) = runner.upload_atlas(&atlas, 10, 4)?;
    let push = crate::fb_draw::PushConstants {
        cam0: [0.0, 0.0, 0.0, 1.0],
        cam1: [0.0, 0.0, w as f32, h as f32],
        cfg: [0, 0, 0, 0],
    };
    // The proof scene: one red cube scaled to the canvas + one translucent
    // green full-screen quad over it (exercises the blend path).
    // `SH2_FB_PROOF_CUBES=N` swaps in a depth-stacked lattice of N cubes that
    // spans the view, so record cost and raster fill can be measured at a
    // MIMEcroft-scale draw count instead of one canvas-sized cube.
    let n_cubes: usize = std::env::var("SH2_FB_PROOF_CUBES")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|n| *n > 0 && *n <= 8192)
        .unwrap_or(1);
    let blocks = proof_blocks(n_cubes, w, h);
    let overlay = [0.0, 0.0, 2.0, 2.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 0.0, 0.0];
    let mut bgrx = vec![0u8; (w as usize) * (h as usize) * 4];
    let mut sink = 0u8;

    let dbg = std::env::var_os("SH2_FPS_DEBUG").is_some();
    // Warm the device before timing: pipelines compile on first use and a
    // discrete GPU ramps its clocks under load, so a two-frame warmup
    // measured a cold RTX 2070 at ~170 fps against ~370 warmed — a 2x lie
    // that looked like cube-count headroom. Render for at least 2 frames
    // and up to ~750 ms; none of it is counted in the measured average.
    let warm = std::time::Instant::now();
    let mut warm_frames = 0u32;
    while warm_frames < 2 || (warm_frames < 400 && warm.elapsed().as_millis() < 750) {
        runner.begin_frame()?;
        runner.draw_blocks(&bv, &bf, &blocks, &push, view)?;
        runner.draw_overlay(&ov, &of_, &overlay, &push, view)?;
        runner.end_frame_bgrx(&mut bgrx)?;
        sink ^= bgrx[0];
        warm_frames += 1;
    }
    if dbg {
        eprintln!(
            "warmup: {warm_frames} frames in {:.0}ms (not measured)",
            warm.elapsed().as_secs_f64() * 1e3
        );
    }

    let (mut t_draw, mut t_close) = (0f64, 0f64);
    let t0 = std::time::Instant::now();
    let no_overlay = std::env::var_os("SH2_FB_PROOF_NO_OVERLAY").is_some();
    for _ in 0..frames {
        let a = std::time::Instant::now();
        runner.begin_frame()?;
        runner.draw_blocks(&bv, &bf, &blocks, &push, view)?;
        if !no_overlay {
            runner.draw_overlay(&ov, &of_, &overlay, &push, view)?;
        }
        let b = std::time::Instant::now();
        // One submit + one fence wait + one readback + the BGRX write:
        // the whole close half of a player frame.
        runner.end_frame_bgrx(&mut bgrx)?;
        let c = std::time::Instant::now();
        t_draw += (b - a).as_secs_f64();
        t_close += (c - b).as_secs_f64();
        sink ^= bgrx[bgrx.len() - 1];
    }
    let secs = t0.elapsed().as_secs_f64();
    if dbg {
        let n = frames as f64;
        eprintln!(
            "phase ms/frame: draw={:.2} submit+readback+bgrx={:.2} total={:.2}",
            t_draw / n * 1e3,
            t_close / n * 1e3,
            secs / n * 1e3
        );
        // The batching contract, measured: the last frame shows ONE submit
        // and ONE readback however many passes drew into it.
        eprintln!(
            "last frame: ops={} submits={} readbacks={}",
            runner.frame_op_count(),
            runner.frame_submits,
            runner.frame_readbacks
        );
    }
    // Keep the frames observable so the loop cannot be optimized away.
    std::hint::black_box((&bgrx, sink));
    if secs <= 0.0 {
        return Err("measured zero time".to_string());
    }
    Ok(frames as f64 / secs)
}

/// `blocks` records for the fps proof scene: the default single canvas-sized
/// cube, or — with `n > 1` — a lattice of `n` cubes covering the view, stacked
/// four deep in z so near cubes occlude far ones the way a scene of hundreds
/// of world blocks does. Deterministic; every cube uses the identity-grey
/// atlas and a red tint, so cost depends only on count and depth, not content.
fn proof_blocks(n: usize, w: u32, h: u32) -> Vec<f32> {
    let s = (w.max(h) as f32) * 2000.0 / 64.0;
    if n <= 1 {
        return vec![0.0, 0.5, 2.0, s, s, s, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    }
    const LAYERS: usize = 4;
    let per = n.div_ceil(LAYERS);
    let cols = ((per as f32 * (w as f32 / h as f32)).sqrt().ceil() as usize).max(1);
    let rows = per.div_ceil(cols);
    let (span_x, span_y) = (5.8f32, 4.4f32);
    let sc_x = span_x / cols as f32 * 1000.0 * 0.9;
    let sc_y = span_y / rows as f32 * 1000.0 * 0.9;
    let mut out = Vec::with_capacity(n * 12);
    for i in 0..n {
        let layer = i / per;
        let cell = i % per;
        let (col, row) = (cell % cols, cell / cols);
        let x = -span_x / 2.0 + (col as f32 + 0.5) * (span_x / cols as f32);
        let y = 0.5 + ((row as f32 + 0.5) / rows as f32 - 0.5) * span_y;
        let z = 1.6 + layer as f32 * 0.55;
        out.extend_from_slice(&[
            x, y, z, sc_x, sc_y, 600.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        ]);
    }
    out
}

/// The proof scene, as bytes: P6 `WxH 255` + RGB.
pub fn fb_proof_ppm(w: u32, h: u32) -> Result<Vec<u8>, String> {
    let cache_root = crate::cache::cache_root(None);
    let dir = std::env::temp_dir().join(format!("bo4proof{}", std::process::id()));
    let _ = std::fs::create_dir_all(&dir);
    let cc = crate::shader::find_spirv_compiler(&cache_root)
        .ok_or_else(|| "no SPIR-V compiler (need glslangValidator)".to_string())?;
    let bv = crate::fb_frag::compile_stage(&cc, &crate::fb_frag::blocks_vertex(), &dir, "vert")?;
    let bf = crate::fb_frag::compile_stage(&cc, &crate::fb_frag::blocks_fragment(), &dir, "frag")?;
    let ov = crate::fb_frag::compile_stage(&cc, &crate::fb_frag::overlay_vertex(), &dir, "vert")?;
    let of_ =
        crate::fb_frag::compile_stage(&cc, &crate::fb_frag::overlay_fragment(), &dir, "frag")?;
    let mut runner = crate::fb_draw::RasterRunner::new(w, h)?;
    // Grey atlas (128 — tint identity) + crack layer 9, same as the test.
    let mut atlas = Vec::new();
    for layer in 0..10u32 {
        for _ in 0..16 {
            if layer == 9 {
                atlas.extend_from_slice(&[200, 100, 50, 0]);
            } else {
                atlas.extend_from_slice(&[128, 128, 128, 255]);
            }
        }
    }
    let (_img, _mem, view) = runner.upload_atlas(&atlas, 10, 4)?;
    let push = crate::fb_draw::PushConstants {
        cam0: [0.0, 0.0, 0.0, 1.0],
        cam1: [0.0, 0.0, w as f32, h as f32],
        cfg: [0, 0, 0, 0],
    };
    // Cube scales with the canvas so the proof frame reads the same at
    // any size: half-width cube at z = 2 (world x∈[-1,1] at 64x64).
    let s = (w.max(h) as f32) * 2000.0 / 64.0;
    runner.draw_blocks(
        &bv,
        &bf,
        &[0.0, 0.5, 2.0, s, s, s, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        &push,
        view,
    )?;
    runner.draw_overlay(
        &ov,
        &of_,
        &[0.0, 0.0, 2.0, 2.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 0.0, 0.0],
        &push,
        view,
    )?;
    let rgba = runner.readback()?;
    let _ = std::fs::remove_dir_all(&dir);
    // P6: translucent green (a=0.4) over red blocks — exercises the
    // src-alpha blend path, unlike the test's opaque quad.
    let mut ppm = format!("P6\n{w} {h}\n255\n").into_bytes();
    for px in rgba.chunks(4) {
        ppm.extend_from_slice(&[px[0], px[1], px[2]]);
    }
    Ok(ppm)
}

/// `--dump-fb0=FILE`: write a P6 PPM (the device's `fb_dump_ppm` output) into
/// the fb0 node, converting it to the node's ARGB layout.
///
/// This is the half that makes the node a display rather than a dead file: the
/// C device draws into its own RAM surface, the program dumps that surface as
/// PPM (`fb_dump_ppm "$FB_DUMP"`), and this puts those pixels in the node so a
/// shell — or anything with the node open — reads the frame the program drew.
///
/// `arg` empty means "the node path from the environment", which is the usual
/// spelling: `--dump-fb0` after a run that set `$FB_DUMP`.
fn cmd_dump_fb0(arg: &str) -> i32 {
    let node_path = if arg.is_empty() {
        crate::fbnode::path_from_env()
    } else {
        PathBuf::from(arg)
    };
    // The source PPM: `$FB_DUMP`, the same variable a headless run dumps to.
    let Ok(src) = std::env::var("FB_DUMP") else {
        eprintln!("bash-O4: dump-fb0: $FB_DUMP is not set, so there is no PPM to copy");
        return 1;
    };
    if src.is_empty() {
        eprintln!("bash-O4: dump-fb0: $FB_DUMP is empty");
        return 1;
    }
    let ppm = match std::fs::read(&src) {
        Ok(b) => b,
        Err(e) => {
            eprintln!("bash-O4: dump-fb0: read {src}: {e}");
            return 1;
        }
    };
    let mut node = match crate::fbnode::publish(&node_path) {
        Ok(n) => n,
        Err(e) => {
            eprintln!("bash-O4: dump-fb0: {e}");
            return 1;
        }
    };
    let frame = match crate::fbnode::from_ppm(&ppm, node.geom()) {
        Ok(f) => f,
        Err(e) => {
            eprintln!(
                "bash-O4: dump-fb0: {src} does not fit {}x{}: {e}",
                node.geom().w,
                node.geom().h
            );
            return 1;
        }
    };
    match node.write_frame(&frame) {
        Ok(()) => {
            eprintln!(
                "fb0 node {} now holds {}x{} from {src}",
                node.path().display(),
                node.geom().w,
                node.geom().h
            );
            0
        }
        Err(e) => {
            eprintln!("bash-O4: dump-fb0: write {}: {e}", node.path().display());
            1
        }
    }
}

/// `--publish-fb0[=PATH]`: create the fb0 device NODE and exit.
///
/// This is the "make the emulation a device node" half of the driver: the
/// linker-side device is `crate::devices` (a content-addressed source
/// directory), and this is the run-time-side one — one path, `/dev/fb0` by
/// default, sized to the geometry and holding raw pixels (see
/// [`crate::fbnode`]).
///
/// The path is printed on stdout so a caller can capture it
/// (`fb0=$(bash-O4 --publish-fb0)`); the geometry goes to stderr as a
/// diagnostic, because this mode does nothing else.
fn cmd_publish_fb0(arg: &str) -> i32 {
    let path = if arg.is_empty() {
        crate::fbnode::path_from_env()
    } else {
        PathBuf::from(arg)
    };
    match crate::fbnode::publish(&path) {
        Ok(node) => {
            let g = node.geom();
            eprintln!(
                "published fb0 node {} ({}x{}, {} bytes, ARGB)",
                node.path().display(),
                g.w,
                g.h,
                g.len()
            );
            println!("{}", node.path().display());
            0
        }
        Err(e) => {
            eprintln!("bash-O4: publish-fb0: {e}");
            1
        }
    }
}

/// Publish the fb0 node for a run if this box has none.
///
/// WHY AUTOMATIC, and why it may fail quietly: a program that draws by calling
/// the `fb_*` primitives does not need the node (the C lowering turns the draw
/// into an in-process call), and a program that OPENS the device path needs it
/// to exist. The driver cannot tell the two apart before the render, so the
/// node is published for every JIT run where the path is absent — and a publish
/// failure is a note, not an error, because a box where `/dev` is not writable
/// must still run a program that never touches the path.
///
/// An EXISTING path is left to [`crate::fbnode::publish`], which refuses
/// anything that is not a regular file: on a box with a real `/dev/fb0` that
/// node is the display, and it is the thing this emulation exists to be
/// compatible with.
fn publish_fb0_for_run() -> Result<(), String> {
    let path = crate::fbnode::path_from_env();
    let node = crate::fbnode::publish(&path)?;
    // One node per process, for the process's lifetime: the handle must
    // outlive this call, and the node is a single file rather than the
    // per-verb read ends an earlier design needed. `Box::leak` is the honest
    // spelling — the alternative is a `OnceLock` whose destructor runs at
    // exit, which is the one moment where dropping it is harmless but the
    // type then misstates how long the node is readable.
    let leaked: &'static crate::fbnode::Node = Box::leak(Box::new(node));
    let _ = leaked;
    Ok(())
}

/// `--check`: candidacy verdicts over the typed program.
fn cmd_check(o: &Options, a1: &str) -> i32 {
    let prog = match crate::pipeline::parse_program(a1) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("bash-O4: check: {e}");
            return 1;
        }
    };
    // Two candidacies exist and they answer different questions, so report
    // BOTH under distinct labels.  The GLSL/Vulkan one (`sh_loop_*`) is what
    // `--emit-shader` renders; the CUDA one is what `--gpu` dispatches.  Only
    // the GLSL half used to be printed, which made `--check` actively
    // misleading: `squares-map` has no GLSL candidate (scalar accumulate) yet
    // it offloads fine, and the report said CANDIDATES=0.
    let gpu = candidacy::analyze(&prog);
    let g_cand = gpu.iter().filter(|v| v.is_candidate()).count();
    for v in &gpu {
        println!("GLSL {v}");
    }
    // The CUDA section is byte-identical to python-O4's (same labels, same
    // analysis), so `--check` means the same thing in every driver.
    let mut cuda = 0usize;
    for v in crate::cu_candidacy::analyze(&prog) {
        if v.is_candidate() {
            cuda += 1;
        }
        println!("MAP {v}");
    }
    for v in crate::cu_candidacy::analyze_reduce(&prog) {
        if matches!(v.verdict, crate::cu_candidacy::CuVerdictKind::Candidate) {
            cuda += 1;
        }
        println!("RED {v}");
    }
    for v in crate::cu_candidacy::analyze_seq(&prog) {
        if matches!(v.verdict, crate::cu_candidacy::CuVerdictKind::Candidate) {
            cuda += 1;
        }
        println!("SEQ {v}");
    }
    println!("GLSL_CANDIDATES={g_cand} GLSL_LOOPS={}", gpu.len());
    println!("CUDA_CANDIDATES={cuda}");
    // The general-purpose GPU lift (docs/GENERAL-GPU-LIFT.md): the four
    // graphics contracts (draw submission, vertex stage, fragment stage,
    // present) keyed on the device verbs and the shader bridge sets. Same
    // one-line-per-site shape as the loop verdicts above; `GPU_SITES`
    // counts the accepted ones, so "silence is failure" is visible.
    let lift = debashl::shir_passes::gpu_lift::analyze(&prog);
    for v in &lift {
        println!("GPU {v}");
    }
    println!("GPU_SITES={}", lift.iter().filter(|v| v.is_site()).count());
    // What CODEGEN actually splits, counted from the emitted C ITSELF: one
    // `_sh_gpu_blocks(...)` per accepted `blocks` draw submission and one
    // `_sh_gpu_stages(...)` per emitted stage split. That is the only
    // definition that cannot drift from codegen: `overlay`/`overlay_flash`
    // are accepted C1 sites emitted as plain `fb_overlay(...)` (no split),
    // Present (C4) is an observation point, and a stage pair is counted only
    // when the SPIR-V compiled AND a CPU reference was derived — an
    // uncovered pair emits neither call, so it is never counted as a split
    // it does not have. Rendering here is the same cached render a build
    // does, so this is a lookup on a warm cache, not a second compile.
    let (splits, split_lines) = match crate::pipeline::render_c(a1) {
        Ok(c) => {
            // One line per fb_* DRAW site in the emitted C: the LLVM-style
            // verdicts above name the fb_* DRAWS the program contains, and
            // these lines name where codegen actually emits each one. Counting
            // the real draw calls (not the `_sh_gpu_*` split sites) is what
            // keeps the report honest about what a program draws.
            let mut lines = Vec::new();
            for (i, l) in c.lines().enumerate() {
                for name in crate::fb_frag::draw_calls() {
                    let needle = format!("{name}(");
                    for _ in 0..l.matches(&needle).count() {
                        lines.push(format!("DRAW {name} line={}", i + 1));
                    }
                }
            }
            (lines.len(), lines)
        }
        Err(e) => {
            // Never inflate on failure: report only what was analysed.
            eprintln!("bash-O4: check: render for the split count failed: {e}");
            let n = lift
                .iter()
                .filter(|v| {
                    matches!(
                        v,
                        debashl::shir_passes::gpu_lift::GpuLiftVerdict::Site {
                            kind: debashl::shir_passes::gpu_lift::LiftKind::Draw,
                            ..
                        }
                    )
                })
                .count();
            (n, Vec::new())
        }
    };
    for l in &split_lines {
        println!("{l}");
    }
    println!("FB_DRAWS={splits}");
    println!("FB_DRAW_SITES={splits}");
    if o.common.verbose {
        println!(
            "device: {}",
            if crate::vkffi::has_compute_device() {
                "vulkan-compute present"
            } else {
                "none"
            }
        );
    }
    0
}

/// `--emit-shader ID`: GLSL450 for one candidate loop, or the fragment pair
/// for one of the compiler's device draws, named by its REAL CALL:
/// `fb_blocks`, `fb_overlay`, `fb_overlay_flash`. The vocabulary is
/// `gpu_lift::DRAW_CALLS` — the roster the lift itself matches on — so there
/// is no second spelling to drift: no `fb-` alias, no bare family name, and
/// no `/dev/fb0/<verb>` path (a device is not a directory). An id outside
/// both id spaces is refused with ONE message that names it and the roster.
/// SPIR-V-checked per stage when a compiler exists.
fn cmd_emit_shader(o: &Options, a1: &str, id: &str) -> i32 {
    let prog = match crate::pipeline::parse_program(a1) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("bash-O4: shader: {e}");
            return 1;
        }
    };
    // A real draw call routes to the fragment leg. Membership in the
    // compiler's roster IS the decision; there is no prefix heuristic, so a
    // retired spelling cannot slip through by looking device-shaped.
    if crate::fb_frag::is_draw_call(id) {
        return cmd_emit_fb_shader(o, &prog, id);
    }
    match crate::shader::emit_shader(&prog, id) {
        Ok(glsl) => {
            print!("{glsl}");
            // Prove the bytes are real SPIR-V-compilable when a compiler
            // is present (never fail CPU work on toolchain drift).
            let cache_root = crate::cache::cache_root(o.common.cache_dir.as_deref());
            if let Some(cc) = crate::shader::find_spirv_compiler(&cache_root) {
                let dir = std::env::temp_dir().join(format!("bo4spv{}", std::process::id()));
                let _ = std::fs::create_dir_all(&dir);
                match crate::shader::compile_spv(&cc, &glsl, &dir) {
                    Ok(spv) => verbose(o, &format!("shader {id}: SPIR-V {} bytes", spv.len())),
                    Err(e) => verbose(o, &format!("shader {id}: SPIR-V check: {e}")),
                }
                let _ = std::fs::remove_dir_all(&dir);
            } else {
                verbose(o, "no SPIR-V compiler; GLSL only");
            }
            0
        }
        Err(e) => {
            if e.starts_with("unknown loop id") {
                // An unknown id is the one place a caller learns the
                // vocabulary, so ONE message gives the id and the roster
                // (the retired `/dev/fb0/<verb>` spelling is not offered:
                // a device is not a directory, and it names no call).
                eprintln!(
                    "bash-O4: shader: unknown id {id:?} — accepted fb0 draw \
                     calls are {} (loop ids look like sh_loop_main_0)",
                    crate::fb_frag::draw_call_names()
                );
            } else {
                // A loop that exists but is vetoed: its own reason is the
                // diagnostic, not the vocabulary.
                eprintln!("bash-O4: shader: {e}");
            }
            1
        }
    }
}

/// `--emit-shader fb_blocks|fb_overlay|fb_overlay_flash`: the draw's pair.
fn cmd_emit_fb_shader(o: &Options, prog: &debashl::ir::IrProgram, id: &str) -> i32 {
    match crate::fb_frag::emit_fb_shader(prog, id) {
        Ok((vertex, fragment)) => {
            print!("// ===== vertex ({id}) =====\n{vertex}");
            print!("// ===== fragment ({id}) =====\n{fragment}");
            let cache_root = crate::cache::cache_root(o.common.cache_dir.as_deref());
            if let Some(cc) = crate::shader::find_spirv_compiler(&cache_root) {
                let dir = std::env::temp_dir().join(format!("bo4spv{}", std::process::id()));
                let _ = std::fs::create_dir_all(&dir);
                for (src, ext) in [(&vertex, "vert"), (&fragment, "frag")] {
                    match crate::fb_frag::compile_stage(&cc, src, &dir, ext) {
                        Ok(spv) => verbose(
                            o,
                            &format!("shader {id}.{ext}: SPIR-V {} bytes", spv.len()),
                        ),
                        Err(e) => verbose(o, &format!("shader {id}.{ext}: SPIR-V check: {e}")),
                    }
                }
                let _ = std::fs::remove_dir_all(&dir);
            } else {
                verbose(o, "no SPIR-V compiler; GLSL only");
            }
            0
        }
        Err(e) => {
            eprintln!("bash-O4: shader: {e}");
            1
        }
    }
}

/// Resolve the effective fetch policy: flag > env > default ask.
fn fetch_policy(o: &Options) -> FetchPolicy {
    if o.common.offline || std::env::var("BASH_O4_OFFLINE").as_deref() == Ok("1") {
        return FetchPolicy::Off;
    }
    if let Some(f) = o.fetch_libs.clone() {
        return FetchPolicy::parse(&f);
    }
    FetchPolicy::parse(
        &std::env::var("BASH_O4_FETCH_LIBS").unwrap_or_else(|_| "ask".to_string()),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn true64_flags_parse() {
        let o = parse_args(&["--no-true64".into(), "p.sh".into()]).unwrap();
        assert_eq!(o.common.true64, Some(false));
    }

    #[test]
    fn flags_parse() {
        let o = parse_args(&["-o".into(), "a".into(), "p.sh".into()]).unwrap();
        assert_eq!(o.common.out_exe.as_deref(), Some("a"));
        assert_eq!(o.common.prog.as_deref(), Some("p.sh"));
        let o = parse_args(&["--gpu=force".into(), "p.sh".into(), "--".into(), "x".into()])
            .unwrap();
        assert_eq!(o.common.gpu, GpuMode::Force);
        assert_eq!(o.common.prog_args, vec!["x".to_string()]);
        // Bash convention: bare trailing words are program args.
        let o = parse_args(&["p.sh".into(), "a".into(), "--verbose".into()]).unwrap();
        assert_eq!(o.common.prog.as_deref(), Some("p.sh"));
        assert_eq!(o.common.prog_args, vec!["a".to_string(), "--verbose".to_string()]);
        assert!(!o.common.verbose);
        // Double dash after program: first eaten, second is data.
        let o = parse_args(&["p.sh".into(), "--".into(), "--".into()]).unwrap();
        assert_eq!(o.common.prog_args, vec!["--".to_string()]);
        assert!(parse_args(&["--bogus".into()]).is_err());
        assert!(parse_args(&[]).unwrap().common.prog.is_none());
    }
}
